;;; agent-fleet-rex.el --- Optional local Rex viewer -*- lexical-binding: t; -*-
;;; Commentary:
;; Each request opens one hc attach client.  Rex owns the viewer thereafter.
;;; Code:
(require 'agent-fleet-project)
(require 'json)
(require 'seq)

(defun agent-fleet-rex--call (&rest args)
  "Run a local Rex command with ARGS and return its JSON reply."
  (let* ((default-directory (expand-file-name "~/"))
         (process-environment (herdr-core-environment))
         (server (getenv "REX_SERVER")))
    (unless (or (string-empty-p (or server "")) (string-prefix-p "unix:/" server))
      (user-error "Fleet only supports a local Rex server"))
    ;; Pass the pinned Core endpoint only to hc, never to a new Rex server.
    (dolist (key '("REX_BLOCK" "REX_SESSION" "REX_CLIENT" "HC_SOCKET" "HC_SESSION"))
      (setenv key nil))
    (with-temp-buffer
      (unless (eq 0 (apply #'call-process "rex" nil t nil "--timeout=2s" args))
        (error "Rex: %s" (string-trim (buffer-string))))
      (goto-char (point-min))
      (json-parse-buffer :object-type 'plist))))

(defun agent-fleet-rex--session-id (sessions label)
  "Return the unique session ID for LABEL in SESSIONS, if present."
  (unless (vectorp sessions) (error "Invalid Rex session list"))
  (let (id)
    (seq-doseq (session sessions)
      (when (equal label (plist-get session :label))
        (when id (user-error "Multiple Rex sessions named %s" label))
        (setq id (plist-get session :session_id))
        (unless (and (stringp id) (string-prefix-p "session:" id))
          (error "Missing Rex session ID"))))
    id))

(defun agent-fleet-rex--project-name (cwd)
  "Use Dashboard's Project naming rules for the agent's local CWD."
  (unless (and (stringp cwd) (file-name-absolute-p cwd) (not (file-remote-p cwd)))
    (user-error "Invalid local working directory"))
  (let* ((context (agent-fleet-project--context cwd t))
         (root (plist-get context :root)))
    (unless (memq (plist-get context :state) '(project none))
      (user-error "Agent working directory unavailable"))
    (if (not root) "No Project"
      (let* ((roots (cons root (mapcar #'agent-fleet-project-for-agent (agent-fleet-agents))))
             (name (gethash root (agent-fleet-project--short-labels roots))))
        (when (or (equal name "No Project") (string-prefix-p "-" name))
          (setq name (concat "./" name)))
        (if (<= (length name) 128) name
          (concat (substring name 0 115) "-" (substring (secure-hash 'sha256 root) 0 12)))))))

(defun agent-fleet-rex--open (record automatic)
  "Open a Rex window for RECORD, leaving focus unchanged when AUTOMATIC."
  (let* ((control herdr-core--control)
         (cwd (plist-get record :cwd))
         (name (agent-fleet-rex--project-name cwd))
         (address (plist-get record :address))
         (title (format "[%s] %s" address (agent-fleet-name record)))
         (title (if (> (length title) 128) (concat (substring title 0 127) "…") title))
         (process-environment (herdr-core-environment))
         (socket (getenv "HC_SOCKET"))
         (session (getenv "HC_SESSION")))
    (unless (and socket (file-name-absolute-p socket) session (not (string-empty-p session)))
      (error "Missing pinned Core endpoint"))
    (let* ((sessions (plist-get (agent-fleet-rex--call "ls" "--json") :sessions))
           (id (agent-fleet-rex--session-id sessions name))
           (args (if id (list "window" "new" "-s" id title (if automatic "--focus=false" "--focus=true"))
                   (list "new" name "--window" title))))
      (unless (and (eq herdr-core--state 'connected) (eq control herdr-core--control))
        (error "Core connection changed"))
      (let* ((reply (apply #'agent-fleet-rex--call
                           (append args (list "--json" "--shell=none" "--cwd" cwd
                                              "--env" (concat "HC_SOCKET=" socket)
                                              "--env" (concat "HC_SESSION=" session)
                                              "--" herdr-core--program "attach" address))))
             (window (if id reply (seq-first (plist-get reply :initial_windows)))))
        (unless (and (stringp (plist-get window :window_id)) (seq-first (plist-get window :block_ids)))
          (error "Rex window creation unconfirmed: %S" reply))
        (unless automatic (message "Opened [%s] in Rex session %s" address name))))))

;;;###autoload
(defun agent-fleet-attach-rex (target &optional automatic)
  "Open a new Rex viewer for TARGET.  AUTOMATIC preserves the active Rex window."
  (interactive (list (agent-fleet-current-target)))
  (let ((record (agent-fleet-resolve target t)))
    (unless (agent-fleet--attachable-p record)
      (user-error "Terminal is finished or recovering"))
    (agent-fleet-rex--open record automatic)))

(defun agent-fleet-rex--after-launch (reference control)
  "Attach REFERENCE only if the original CONTROL connection is still live."
  (condition-case err
      (progn
        (unless (and (eq control herdr-core--control) (eq herdr-core--state 'connected))
          (error "Core connection changed"))
        (agent-fleet-attach-rex reference t))
    (error
     (let ((summary (format "Rex: %s" (herdr-core-error-message err))))
       (agent-fleet--remember-control-result 'rex reference nil err summary)
       (message "%s" summary)))))

(provide 'agent-fleet-rex)
;;; agent-fleet-rex.el ends here
