;;; agent-fleet-rex.el --- Optional local Rex viewer -*- lexical-binding: t; -*-
;;; Commentary:
;; Rex runs only the pinned hc attach client.  Serialize session discovery
;; and window creation because Rex permits duplicate session labels.
;;; Code:
(require 'agent-fleet)
(require 'json)
(require 'seq)

(defconst agent-fleet-rex--session "agent-fleet")
(defvar agent-fleet-rex--queue nil
  "Pending (CONTROL REFERENCE MANUAL) requests, including the active one.")
(defvar agent-fleet-rex--viewers (make-hash-table :test 'equal)
  "Pinned terminal references mapped to (SESSION-ID . BLOCK-ID) opened here.")

;;;###autoload
(defun agent-fleet-attach-rex (target)
  "Open or focus a local Rex viewer for the running agent TARGET.
Use the current Fleet target or prompt for a live agent.  Leave the
Emacs window unchanged.  This works independently of automatic attachment."
  (interactive (list (agent-fleet-current-target)))
  ;; An attached Emacs viewer may precede the terminal's creation event.
  (let ((record (agent-fleet-resolve target t)))
    (unless (agent-fleet--attachable-p record)
      (user-error "Terminal is finished or recovering; inspect its details"))
    (agent-fleet-rex--enqueue (agent-fleet-reference record) t)
    (message "Opening [%s] in Rex…" (plist-get record :address))))

(defun agent-fleet-rex--enqueue (reference &optional manual)
  "Queue a Rex viewer for REFERENCE, requesting focus when MANUAL."
  (let ((job (list herdr-core--control reference manual)))
    (unless agent-fleet-rex--queue
      (run-at-time 0 nil #'agent-fleet-rex--start))
    (setq agent-fleet-rex--queue (nconc agent-fleet-rex--queue (list job)))))

(defun agent-fleet-rex--finish (&optional err response)
  "Finish one viewer request, preserving ERR and RESPONSE separately from launch."
  (pcase-let ((`(,_ ,reference ,manual) (pop agent-fleet-rex--queue)))
    (when agent-fleet-rex--queue
      (run-at-time 0 nil #'agent-fleet-rex--start))
    (when (or err manual)
      (let ((summary (format "Rex [%s]: %s"
                             (cadr (plist-get reference :fleet-identity))
                             (if err (herdr-core-error-message err)
                               (format "Window selected in %s" agent-fleet-rex--session)))))
        (when err (agent-fleet--remember-control-result 'rex reference response err summary))
        (message "%s" summary)))))

(defun agent-fleet-rex--target ()
  "Return the queued local address only on the original Core connection."
  (pcase-let ((`(,control ,reference ,_) (car agent-fleet-rex--queue)))
    (unless (and (eq herdr-core--state 'connected) (eq control herdr-core--control))
      (error "Core connection changed"))
    (herdr-core-identity-address (plist-get reference :fleet-identity))))

(defun agent-fleet-rex--call (args next)
  "Run rex with ARGS asynchronously, parsing JSON for NEXT when requested."
  (let* ((default-directory (expand-file-name "~/"))
         (process-environment (herdr-core-environment))
         (server (getenv "REX_SERVER"))
         (rex (or (executable-find "rex") (user-error "Cannot find rex on exec-path")))
         (output ""))
    (when (and server (not (string-empty-p server))
               (not (string-prefix-p "unix:/" server)))
      (user-error "Fleet only supports a local Rex server"))
    ;; Only the attach window should inherit Fleet's Core endpoint, even
    ;; when the CLI starts a new local Rex server.
    (dolist (key '("REX_BLOCK" "REX_SESSION" "REX_CLIENT" "HC_SOCKET" "HC_SESSION"))
      (setenv key nil))
    (make-process
     :name "fleet-rex" :noquery t :connection-type 'pipe :coding 'utf-8-unix
     :command (append (list rex "--timeout=5s") args)
     :filter (lambda (_process chunk) (setq output (concat output chunk)))
     :sentinel
     (lambda (process _event)
       (when (memq (process-status process) '(exit signal))
         (condition-case err
             (progn
               (unless (zerop (process-exit-status process))
                 (error "rex exited with %s: %s" (process-exit-status process)
                        (string-trim output)))
               (funcall next (if (member "--json" args)
                                 (json-parse-string output :object-type 'plist)
                               output)))
           ((error quit) (agent-fleet-rex--finish err output))))))))

(defun agent-fleet-rex--session-id (reply)
  "Find the unique Fleet session in REPLY, or nil if it does not exist."
  (let ((sessions (plist-get reply :sessions)) id)
    (unless (vectorp sessions) (error "Invalid Rex session list"))
    (seq-doseq (session sessions)
      (when (equal (plist-get session :label) agent-fleet-rex--session)
        (when id (user-error "Multiple Rex sessions named %s" agent-fleet-rex--session))
        (setq id (plist-get session :session_id))
        (unless (and (stringp id) (string-prefix-p "session:" id))
          (error "Missing Rex session ID"))))
    id))

(defun agent-fleet-rex--create (session record socket core-session)
  "Create a viewer in SESSION for RECORD pinned to SOCKET and CORE-SESSION."
  (let* ((address (plist-get record :address))
         (label (format "[%s] %s" address (agent-fleet-name record)))
         (manual (nth 2 (car agent-fleet-rex--queue)))
         (reference (agent-fleet-reference record)))
    (agent-fleet-rex--call
     (append (if session
                 (list "window" "new" "-s" session label (if manual "--focus=true" "--focus=false"))
               (list "new" agent-fleet-rex--session "--window" label))
             (list "--json" "--shell=none"
                   "--env" (concat "HC_SOCKET=" socket)
                   "--env" (concat "HC_SESSION=" core-session)
                   "--" herdr-core--program "attach" address))
     (lambda (reply)
       (let* ((id (or session (plist-get reply :session_id)))
              (window (if session reply (seq-first (plist-get reply :initial_windows))))
              (block (seq-first (plist-get window :block_ids))))
         (unless (and (stringp id) (string-prefix-p "session:" id)
                      (stringp (plist-get window :window_id))
                      (stringp block) (string-prefix-p "block:" block))
           (error "Rex window creation unconfirmed"))
         (puthash reference (cons id block) agent-fleet-rex--viewers)
         (agent-fleet-rex--finish))))))

(defun agent-fleet-rex--open (session block record err)
  "Recheck RECORD or ERR before focusing BLOCK or creating a viewer in SESSION."
  (condition-case problem
      (let* ((reference (cadar agent-fleet-rex--queue))
             (process-environment (herdr-core-environment))
             (socket (getenv "HC_SOCKET"))
             (core-session (getenv "HC_SESSION")))
        (when err (signal (car err) (cdr err)))
        (agent-fleet-rex--target)
        (unless (and socket (file-name-absolute-p socket)
                     core-session (not (string-empty-p core-session)))
          (error "Missing pinned Core endpoint"))
        (unless (and (herdr-core--valid-terminal-p record)
                     (equal reference (agent-fleet-reference record))
                     (agent-fleet--attachable-p record))
          (error "Terminal changed, finished or is recovering"))
        (cond
         ((not block) (agent-fleet-rex--create session record socket core-session))
         ((nth 2 (car agent-fleet-rex--queue))
          (agent-fleet-rex--call (list "block" "focus" "-s" session block)
                                 (lambda (_) (agent-fleet-rex--finish))))
         (t (agent-fleet-rex--finish))))
    ((error quit) (agent-fleet-rex--finish problem record))))

(defun agent-fleet-rex--revalidate (session &optional block)
  "Verify the original terminal before modifying SESSION or focusing BLOCK."
  (herdr-core-request-async
   "terminal.get" (list :terminal (agent-fleet-rex--target))
   (apply-partially #'agent-fleet-rex--open session block) 5))

(defun agent-fleet-rex--select (reply)
  "Find a viewer created by this Emacs in the session listed in REPLY."
  (let* ((session (agent-fleet-rex--session-id reply))
         (known (gethash (cadar agent-fleet-rex--queue) agent-fleet-rex--viewers)))
    (if (and session (equal session (car known)))
        (agent-fleet-rex--call
         (list "block" "ls" "-s" session "--json")
         (lambda (result)
           (let ((blocks (plist-get result :blocks)) found)
             (unless (vectorp blocks) (error "Invalid Rex block list"))
             (seq-doseq (block blocks)
               (let ((id (plist-get block :block_id)))
                 (unless (stringp id) (error "Missing Rex block ID"))
                 (when (equal id (cdr known)) (setq found id))))
             (agent-fleet-rex--revalidate session found))))
      (agent-fleet-rex--revalidate session))))

(defun agent-fleet-rex--start ()
  "Look up the destination before revalidating the queued terminal."
  (condition-case err
      (progn
        (agent-fleet-rex--target)
        (agent-fleet-rex--call '("ls" "--json") #'agent-fleet-rex--select))
    ((error quit) (agent-fleet-rex--finish err))))

(provide 'agent-fleet-rex)
;;; agent-fleet-rex.el ends here
