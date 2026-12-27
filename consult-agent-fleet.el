;;; consult-agent-fleet.el --- Optional Consult selection -*- lexical-binding: t; -*-
;; Package-Requires: ((emacs "29.1") (consult "3.7") (agent-fleet "1.0.0"))
;;; Commentary:
;; Optional explicit Consult entry point using Fleet's shared model.
;;; Code:
(require 'agent-fleet-project)
(declare-function consult--read "consult" (candidates &rest options))

;;;###autoload
(defun consult-agent-fleet ()
  "Find a live Fleet member by ID, location, type, status or title and attach."
  (interactive)
  (unless (require 'consult nil t) (user-error "Install Consult for this command"))
  (herdr-core-connect)
  (let ((choices (agent-fleet-project--choices (agent-fleet-agents)))
        (completion-styles (append completion-styles '(substring))))
    (unless choices (user-error "No Fleet members"))
    (agent-fleet-attach
     (cdr (assoc (consult--read (mapcar #'car choices)
                               :prompt "Agent: " :require-match t :category 'agent-fleet)
                 choices)))))
(provide 'consult-agent-fleet)
;;; consult-agent-fleet.el ends here
