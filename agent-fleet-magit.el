;;; agent-fleet-magit.el --- Optional Magit views -*- lexical-binding: t; -*-
;;; Commentary:
;; Open an agent's actual checkout, preserving attached terminal geometry.
;;; Code:
(require 'agent-fleet)
(defvar magit-display-buffer-function)
(declare-function magit-status "magit-status" (&optional directory))
(declare-function magit-diff-working-tree "magit-diff" (&optional range args files))
(defun agent-fleet-magit--open (target diff)
  "Open TARGET's Magit view; DIFF selects the working-tree diff."
  (let* ((record (agent-fleet-resolve target t))
         (cwd (plist-get record :cwd)))
    (unless (require 'magit nil t) (user-error "Install Magit to review code"))
    (unless (and cwd (not (file-remote-p cwd)) (file-directory-p cwd) (locate-dominating-file cwd ".git"))
      (user-error "Agent has no accessible Git checkout"))
    (agent-fleet-call-with-presentation
     (lambda ()
       (let ((default-directory (file-name-as-directory cwd))
             (magit-display-buffer-function
              (lambda (buffer)
                (agent-fleet-display-window-open buffer)
                (selected-window))))
         (if diff
             (let ((base (agent-fleet-label record "fleet.review-base")))
               (when (and base (not (string-match-p "\\`[0-9a-f]\\{40,64\\}\\'" base)))
                 (user-error "Invalid review base; inspect agent labels"))
               (magit-diff-working-tree base))
           (magit-status cwd))
         (unless (derived-mode-p 'magit-mode)
           (error "Magit did not open a review buffer"))
         (current-buffer))))))
;;;###autoload
(defun agent-fleet-magit-status (target)
  "Open Magit status for TARGET's checkout."
  (interactive (list (agent-fleet-current-target)))
  (agent-fleet-magit--open target nil))
;;;###autoload
(defun agent-fleet-magit-diff (target)
  "Review TARGET's tracked changes, including commits since its recorded base."
  (interactive (list (agent-fleet-current-target)))
  (agent-fleet-magit--open target t))
(provide 'agent-fleet-magit)
;;; agent-fleet-magit.el ends here
