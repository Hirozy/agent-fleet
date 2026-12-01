;;; consult-agent-fleet.el --- Optional Consult selection -*- lexical-binding: t; -*-
;; Package-Requires: ((emacs "29.1") (consult "3.7") (agent-fleet "1.0.0"))
;;; Commentary:
;; Optional explicit Consult entry point using Fleet's shared model.
;;; Code:
(require 'agent-fleet-project)
(declare-function consult--read "consult" (candidates &rest options))

(defun consult-agent-fleet--candidate (record context labels)
  "Describe RECORD using its location CONTEXT and unambiguous path LABELS."
  (let* ((root (plist-get context :root))
         (checkout (plist-get context :checkout))
         (name (agent-fleet-name record))
         (type (agent-fleet-type record))
         (status (plist-get record :status))
         (hint (seq-find (lambda (s) (and (stringp s) (not (string-blank-p s))
                                          (not (member s (list name type)))))
                         (list (plist-get status :title) (plist-get status :msg)
                               (plist-get record :title))))
         (location (string-join
                    (delq nil (list (gethash root labels)
                                    (when (and root checkout (not (equal checkout root)))
                                      (concat "worktree " (gethash checkout labels)))
                                    (agent-fleet-project--directory-note record context)))
                    " › ")))
    (replace-regexp-in-string
     "[[:cntrl:]]+" " "
     (string-join
      (delq nil (list (format "[%s]" (plist-get record :address))
                      location (concat type " / " (agent-fleet-status record))
                      (when hint (string-trim hint))))
      "  ·  "))))

(defun consult-agent-fleet--choices (records)
  "Build searchable candidates pinned to RECORDS before Project discovery."
  (let* ((references (mapcar #'agent-fleet-reference records))
         (contexts (mapcar #'agent-fleet-project--agent-context records))
         (labels (agent-fleet-project--short-labels
                  (cl-loop for ctx in contexts
                           append (list (plist-get ctx :root) (plist-get ctx :checkout))))))
    (cl-mapcar (lambda (r ctx ref)
                 (cons (consult-agent-fleet--candidate r ctx labels) ref))
               records contexts references)))

;;;###autoload
(defun consult-agent-fleet ()
  "Find a live Fleet member by ID, location, type, status or title and attach."
  (interactive)
  (unless (require 'consult nil t) (user-error "Install Consult for this command"))
  (herdr-core-connect)
  (let ((choices (consult-agent-fleet--choices (agent-fleet-agents)))
        (completion-styles (append completion-styles '(substring))))
    (unless choices (user-error "No Fleet members"))
    (agent-fleet-attach
     (cdr (assoc (consult--read (mapcar #'car choices)
                               :prompt "Agent: " :require-match t :category 'agent-fleet)
                 choices)))))
(provide 'consult-agent-fleet)
;;; consult-agent-fleet.el ends here
