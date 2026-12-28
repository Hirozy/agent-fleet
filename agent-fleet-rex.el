;;; agent-fleet-rex.el --- Optional local Rex viewer -*- lexical-binding: t; -*-
;;; Commentary:
;; Rex runs only the pinned hc attach client.  Serialize session discovery
;; and window creation because Rex permits duplicate session labels.
;;; Code:
(require 'agent-fleet)
(require 'agent-fleet-project)
(require 'json)
(require 'seq)

(defvar agent-fleet-rex--queue nil
  "Pending (CONTROL REFERENCE MANUAL) requests, including the active one.")
(defvar agent-fleet-rex--viewers (make-hash-table :test 'equal)
  "Pinned terminal references mapped to (SESSION-ID . BLOCK-ID) opened here.")
(defvar agent-fleet-rex--projects (make-hash-table :test 'equal)
  "Rex session IDs mapped to canonical project roots, or nil for No Project.")

;;;###autoload
(defun agent-fleet-attach-rex (target)
  "Open or focus TARGET in its project's local Rex session.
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

(defun agent-fleet-rex--finish (&optional err response label)
  "Report LABEL on manual success and keep ERR and RESPONSE separate from launch."
  (pcase-let ((`(,_ ,reference ,manual) (pop agent-fleet-rex--queue)))
    (when agent-fleet-rex--queue
      (run-at-time 0 nil #'agent-fleet-rex--start))
    (when (or err manual)
      (let ((summary (format "Rex [%s]: %s"
                             (cadr (plist-get reference :fleet-identity))
                             (if err (herdr-core-error-message err)
                               (format "Window selected in %s" label)))))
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
               (funcall next (if (or (member "--json" args) (equal (car args) "api"))
                                 (json-parse-string output :object-type 'plist)
                               output)))
           ((error quit) (agent-fleet-rex--finish err output))))))))

(defun agent-fleet-rex--session-id (sessions label)
  "Find the unique session named LABEL in SESSIONS, or nil when absent."
  (let (id)
    (unless (vectorp sessions) (error "Invalid Rex session list"))
    (seq-doseq (session sessions)
      (when (equal (plist-get session :label) label)
        (when id (user-error "Multiple Rex sessions named %s" label))
        (setq id (plist-get session :session_id))
        (unless (and (stringp id) (string-prefix-p "session:" id))
          (error "Missing Rex session ID"))))
    id))

(defun agent-fleet-rex--destination (sessions root)
  "Choose a session for canonical ROOT without merging same-named projects."
  (let (known roots)
    (seq-doseq (session sessions)
      (let ((owner (gethash (plist-get session :session_id) agent-fleet-rex--projects :unknown)))
        (cond ((equal owner root) (setq known session))
              ((stringp owner) (push owner roots)))))
    (let* ((label (cond (known (plist-get known :label))
                        ((null root) "No Project")
                        (t (gethash root (agent-fleet-project--short-labels (cons root roots))))))
           ;; Keep the fallback distinct from a real directory named No Project.
           (label (if (and root (not known)
                           (or (equal label "No Project") (string-prefix-p "-" label)))
                      (concat "./" label) label))
           (label (if (> (length label) 128)
                      (concat (substring label 0 115) "-" (substring (secure-hash 'sha256 root) 0 12))
                    label))
           (id (agent-fleet-rex--session-id sessions label)))
      (when (and id (not (equal (gethash id agent-fleet-rex--projects root) root)))
        (user-error "Rex session %s belongs to another project" label))
      (list :root root :label label :id id))))

(defun agent-fleet-rex--selected (destination id block)
  "Remember the confirmed BLOCK in session ID for DESTINATION."
  (puthash (cadar agent-fleet-rex--queue) (cons id block) agent-fleet-rex--viewers)
  (puthash id (plist-get destination :root) agent-fleet-rex--projects)
  (agent-fleet-rex--finish nil nil (plist-get destination :label)))

(defun agent-fleet-rex--create (destination record socket core-session)
  "Create a viewer in DESTINATION for RECORD pinned to SOCKET and CORE-SESSION."
  (let* ((session (plist-get destination :id))
         (address (plist-get record :address))
         (label (format "[%s] %s" address (agent-fleet-name record)))
         (manual (nth 2 (car agent-fleet-rex--queue))))
    (agent-fleet-rex--call
     (append (if session
                 (list "window" "new" "-s" session label (if manual "--focus=true" "--focus=false"))
               (list "new" (plist-get destination :label) "--window" label))
             (list "--json" "--shell=none" "--cwd" (plist-get record :cwd)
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
         (agent-fleet-rex--selected destination id block))))))

(defun agent-fleet-rex--migrate (sessions destination block)
  "Move a confirmed legacy BLOCK from SESSIONS into DESTINATION."
  (let ((id (plist-get destination :id))
        (label (plist-get destination :label))
        (source (plist-get block :source))
        (window (plist-get block :window_id)))
    (unless (and (equal (plist-get source :label) "agent-fleet")
                 (stringp window) (string-prefix-p "window:" window)
                 (plist-get block :solo))
      (user-error "Cannot move a shared or non-Fleet Rex window to %s" label))
    (if id
        (agent-fleet-rex--call
         (list "window" "move" "-s" (plist-get source :session_id) window "--to" id "--focus")
         (lambda (_) (agent-fleet-rex--selected destination id (plist-get block :block_id))))
      ;; Create an empty destination without launching a placeholder shell.
      ;; Check the block layout and Core identity again before the move.
      (agent-fleet-rex--call
       (list "api" "call" "session.create" (json-serialize (list :label label)))
       (lambda (reply)
         (let ((created (plist-get reply :session_id)))
           (unless (and (stringp created) (string-prefix-p "session:" created))
             (error "Rex session creation unconfirmed"))
           (agent-fleet-rex--select
            (list :sessions (vconcat sessions (list (list :session_id created :label label))))
            (list :destination created :window window))))))))

(defun agent-fleet-rex--open (sessions block record err)
  "Check RECORD and ERR before using SESSIONS and an optional existing BLOCK."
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
        (let ((cwd (plist-get record :cwd)))
          (unless (and (stringp cwd) (file-name-absolute-p cwd)
                       (not (file-remote-p cwd)) (file-accessible-directory-p cwd))
            (user-error "Agent working directory is unavailable locally")))
        (let* ((destination (agent-fleet-rex--destination sessions (agent-fleet-project-for-agent record)))
               (id (plist-get destination :id))
               (block-id (plist-get block :block_id)))
          (when (and (plist-get block :destination) (not (equal id (plist-get block :destination))))
            (error "Project changed while preparing Rex window move"))
          (cond
           ((not block) (agent-fleet-rex--create destination record socket core-session))
           ((not (equal id (plist-get (plist-get block :source) :session_id)))
            (agent-fleet-rex--migrate sessions destination block))
           ((nth 2 (car agent-fleet-rex--queue))
            (agent-fleet-rex--call (list "block" "focus" "-s" id block-id)
                                   (lambda (_) (agent-fleet-rex--selected destination id block-id))))
           (t (agent-fleet-rex--selected destination id block-id)))))
    ((error quit) (agent-fleet-rex--finish problem record))))

(defun agent-fleet-rex--revalidate (sessions &optional block)
  "Verify the original terminal before modifying SESSIONS or focusing BLOCK."
  (herdr-core-request-async
   "terminal.get" (list :terminal (agent-fleet-rex--target))
   (apply-partially #'agent-fleet-rex--open sessions block) 5))

(defun agent-fleet-rex--select (reply &optional move)
  "Find the pinned viewer in REPLY.  A pending MOVE requires the same window."
  (agent-fleet-rex--target)
  (let* ((sessions (plist-get reply :sessions))
         (known (gethash (cadar agent-fleet-rex--queue) agent-fleet-rex--viewers))
         (source (and known (seq-find (lambda (s) (equal (car known) (plist-get s :session_id)))
                                      sessions))))
    (unless (vectorp sessions) (error "Invalid Rex session list"))
    (when (and move (not source)) (error "Rex source session disappeared"))
    (if source
        (agent-fleet-rex--call
         (list "block" "ls" "-s" (car known) "--json")
         (lambda (result)
           (let ((blocks (plist-get result :blocks)) found)
             (unless (vectorp blocks) (error "Invalid Rex block list"))
             (seq-doseq (block blocks)
               (let ((id (plist-get block :block_id)))
                 (unless (stringp id) (error "Missing Rex block ID"))
                 (when (equal id (cdr known)) (setq found block))))
             (when (and move (not (equal (plist-get move :window) (plist-get found :window_id))))
               (error "Rex window changed before the move"))
             (when found
               (let* ((window (plist-get found :window_id))
                      (count (cl-count window blocks :key (lambda (b) (plist-get b :window_id))
                                       :test #'equal)))
                 (setq found (list :source source :solo (= count 1) :window_id window
                                   :block_id (cdr known) :destination (plist-get move :destination)))))
             (agent-fleet-rex--revalidate sessions found))))
      (agent-fleet-rex--revalidate sessions))))

(defun agent-fleet-rex--start ()
  "Look up the destination before revalidating the queued terminal."
  (condition-case err
      (progn
        (agent-fleet-rex--target)
        (agent-fleet-rex--call '("ls" "--json") #'agent-fleet-rex--select))
    ((error quit) (agent-fleet-rex--finish err))))

(provide 'agent-fleet-rex)
;;; agent-fleet-rex.el ends here
