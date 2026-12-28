;;; agent-fleet-display-test.el --- Same-window navigation tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'agent-fleet-attach)

(ert-deftest fleet-display-nested-views-return-to-the-same-terminal-window ()
  (save-window-excursion
    (let* ((viewer (generate-new-buffer " *fleet-viewer*"))
           (review (generate-new-buffer " *fleet-review*"))
           (prompt (generate-new-buffer " *fleet-prompt*"))
           (window (selected-window))
           (other (split-window-right))
           (neighbor (window-buffer other))
           (width (window-body-width window)))
      (unwind-protect
          (progn
            (switch-to-buffer viewer)
            (agent-fleet-attach-mode 1)
            (insert "one\ntwo\nthree\nfour\n")
            (goto-char 10)
            (set-window-start window 5)
            (set-window-hscroll window 2)
            (agent-fleet-present-buffer review)
            (insert "review")
            (goto-char 3)
            (agent-fleet-present-buffer prompt)
            (should (eq (selected-window) window))
            (should (eq (window-buffer window) prompt))
            (should (= (window-body-width window) width))
            (agent-fleet-view-quit)
            (should (eq (current-buffer) review))
            (should (= (point) 3))
            (quit-window)
            (should (buffer-live-p review))
            (should (eq (selected-window) window))
            (should (eq (window-buffer window) viewer))
            (should (= (point) 10))
            (should (= (window-start window) 5))
            (should (= (window-hscroll window) 2))
            (should (eq (window-buffer other) neighbor))
            (should-not (agent-fleet-display-window-active-p)))
        (mapc #'kill-buffer (list viewer review prompt))))))

(ert-deftest fleet-display-failed-navigation-restores-the-original-return-path ()
  (save-window-excursion
    (let ((origin (generate-new-buffer " *fleet-origin*"))
          (review (generate-new-buffer " *fleet-review*"))
          (partial (generate-new-buffer " *fleet-partial*")))
      (unwind-protect
          (progn
            (switch-to-buffer origin)
            (dolist (source (list origin review))
              (agent-fleet-present-buffer source)
              (insert "before")
              (goto-char 2)
              (should-error
               (agent-fleet-call-with-presentation
                (lambda ()
                  (agent-fleet-display-window-open partial)
                  (error "Opening failed"))))
              (should (eq (current-buffer) source))
              (should (= (point) 2)))
            (agent-fleet-view-quit)
            (should (eq (current-buffer) origin))
            (should-not (agent-fleet-display-window-active-p)))
        (mapc #'kill-buffer (list origin review partial))))))

(ert-deftest fleet-display-quit-passes-through-ordinary-windows ()
  (should (advice-member-p #'agent-fleet-display--quit-restore-window
                           'quit-restore-window))
  (save-window-excursion
    (let ((window (selected-window)))
      (set-window-parameter window 'agent-fleet-return-stack nil)
      (should (equal (agent-fleet-display--quit-restore-window #'list window 'bury)
                     (list window 'bury))))))

(provide 'agent-fleet-display-test)
;;; agent-fleet-display-test.el ends here
