;;; agent-fleet-rex.el --- Optional local Rex viewer -*- lexical-binding: t; -*-
;;; Commentary:
;; Find hc attach clients by their Rex block labels.  Rex owns the layout.
;;; Code:
(require 'agent-fleet-project)
(require 'json)
(require 'seq)

(defun agent-fleet-rex--call (&rest args)
  "Run a local Rex command with ARGS and return JSON when requested."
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
      (when (member "--json" args)
        (goto-char (point-min))
        (json-parse-buffer :object-type 'plist)))))

(defun agent-fleet-rex--find-id (items key label)
  "Return the unique ID under KEY for LABEL in Rex ITEMS, if present."
  (let ((kind (if (eq key :session_id) "session" "block")) id)
    (unless (vectorp items) (error "Invalid Rex %s list" kind))
    (seq-doseq (item items)
      (when (equal label (plist-get item :label))
        (when id (user-error "Ambiguous Rex %s label: %s" kind label))
        (setq id (plist-get item key))
        (unless (and (stringp id) (string-prefix-p (concat kind ":") id))
          (error "Missing Rex %s ID" kind))))
    id))

(defun agent-fleet-rex--block-label (record)
  "Identify RECORD independently of its name and Rex window title."
  (let ((identity (herdr-core-identity record)))
    (format "fleet-%s-%s" (herdr-core-identity-address identity)
            (substring (secure-hash 'sha256 (json-serialize (vconcat identity))) 0 16))))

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

(defun agent-fleet-rex--create (record name id label automatic)
  "Create a viewer for RECORD with block LABEL in session NAME or existing ID.
Keep the current Rex window active when AUTOMATIC."
  (let* ((cwd (plist-get record :cwd))
         (address (plist-get record :address))
         (title (format "[%s] %s" address (agent-fleet-name record)))
         (title (if (> (length title) 128) (concat (substring title 0 127) "…") title))
         (args (if id (list "window" "new" "-s" id title (if automatic "--focus=false" "--focus=true"))
                 (list "new" name "--window" title)))
         (process-environment (herdr-core-environment))
         (socket (getenv "HC_SOCKET"))
         (session (getenv "HC_SESSION")))
    (unless (and socket (file-name-absolute-p socket) session (not (string-empty-p session)))
      (error "Missing pinned Core endpoint"))
    (let* ((reply (apply #'agent-fleet-rex--call
                         (append args (list "--json" "--shell=none" "--cwd" cwd
                                            "--env" (concat "HC_SOCKET=" socket)
                                            "--env" (concat "HC_SESSION=" session)
                                            "--" herdr-core--program "attach" address))))
           (window (if id reply (seq-first (plist-get reply :initial_windows))))
           (block (seq-first (plist-get window :block_ids)))
           (session-id (or id (plist-get reply :session_id))))
      (unless (and (stringp (plist-get window :window_id))
                   (stringp session-id) (string-prefix-p "session:" session-id)
                   (stringp block) (string-prefix-p "block:" block))
        (error "Rex window creation unconfirmed: %S" reply))
      (condition-case err
          (agent-fleet-rex--call "block" "rename" "-s" session-id block label)
        (error (error "Rex opened %s but could not confirm its label: %s"
                      block (error-message-string err)))))))

(defun agent-fleet-rex--open (record automatic)
  "Reuse or create RECORD's viewer in its Project.  AUTOMATIC skips focus."
  (let* ((control herdr-core--control)
         (name (agent-fleet-rex--project-name (plist-get record :cwd)))
         (label (agent-fleet-rex--block-label record))
         (sessions (plist-get (agent-fleet-rex--call "ls" "--json") :sessions))
         (id (agent-fleet-rex--find-id sessions :session_id name))
         (blocks (and id (agent-fleet-rex--call "block" "ls" "-s" id "--json")))
         (block (and id (agent-fleet-rex--find-id (plist-get blocks :blocks) :block_id label))))
    (unless (and (eq herdr-core--state 'connected) (eq control herdr-core--control))
      (error "Core connection changed"))
    (if block
        (unless automatic (agent-fleet-rex--call "block" "focus" "-s" id block))
      (agent-fleet-rex--create record name id label automatic))
    (unless automatic
      (message "%s [%s] in Rex session %s" (if block "Focused" "Opened") (plist-get record :address) name))))

;;;###autoload
(defun agent-fleet-attach-rex (target &optional automatic)
  "Focus or open TARGET in Rex.
AUTOMATIC preserves the active Rex window and skips a missing Rex CLI."
  (interactive (list nil))
  (if (not (executable-find "rex"))
      (unless automatic
        (user-error "Cannot find rex. Install the Rex CLI or add its directory to Emacs's exec-path"))
    (when (called-interactively-p 'any)
      (setq target (agent-fleet-current-target)))
    (let ((record (agent-fleet-resolve target t)))
      (unless (agent-fleet--attachable-p record)
        (user-error "Terminal is finished or recovering"))
      (agent-fleet-rex--open record automatic))))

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
