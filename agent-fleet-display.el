;;; agent-fleet-display.el --- Same-window navigation for agent-fleet views -*- lexical-binding: t; -*-

;; Copyright (C) 2026  agent-fleet contributors

;; Author: agent-fleet
;; Keywords: processes, tools, convenience
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Fleet views share a per-window return path.  Save the buffer, point and
;; scrolling at each step, including row identities for changing lists.

;;; Code:

(require 'subr-x)

;;; Same-window review navigation

(defvar agent-fleet-display--window-calling nil)

(defun agent-fleet-display-window-active-p (&optional window)
  "Whether WINDOW displays the top of a Fleet review return stack."
  (let* ((window (or window (selected-window)))
         (entry (car (window-parameter window 'agent-fleet-return-stack))))
    (and entry (eq (car entry) (window-buffer window)))))

(defun agent-fleet-display--window-save (window &optional context)
  "Save WINDOW's buffer and viewing position with optional view CONTEXT."
  (with-current-buffer (window-buffer window)
    (list (current-buffer) (copy-marker (window-point window))
          (copy-marker (window-start window)) (window-hscroll window)
          (window-vscroll window t)
          (agent-fleet-display--row-position (window-point window))
          (agent-fleet-display--row-position (window-start window))
          context)))

(defun agent-fleet-display-window-context ()
  "Return the current view's context while its origin is still live."
  (when (and (eq (current-buffer) (window-buffer))
             (agent-fleet-display-window-active-p))
    (let ((saved (cdar (window-parameter nil 'agent-fleet-return-stack))))
      (when (buffer-live-p (car saved)) (nth 7 saved)))))

(defun agent-fleet-display--row-position (position)
  "Capture a tabulated row identity and column at POSITION, when present."
  (when-let* ((id (get-text-property position 'tabulated-list-id)))
    (save-excursion
      (goto-char position)
      (cons id (current-column)))))

(defun agent-fleet-display--resolve-position (saved index)
  "Resolve point or start INDEX in SAVED, surviving a tabulated view redraw."
  (with-current-buffer (car saved)
    (let ((row (nth (+ index 4) saved)))
      (if (not row) (nth index saved)
        (save-excursion
          (goto-char (point-min))
          (while (and (not (eobp))
                      (not (equal (get-text-property (point) 'tabulated-list-id) (car row))))
            (goto-char (next-single-property-change (point) 'tabulated-list-id nil (point-max))))
          (if (eobp)
              ;; A removed row returns to a remaining record, never a heading.
              (or (and (= index 1)
                       (text-property-not-all (point-min) (point-max) 'tabulated-list-id nil))
                  (point-min))
            (move-to-column (cdr row))
            (point)))))))

(defun agent-fleet-display--window-restore (window saved)
  "Restore SAVED in WINDOW without changing the window layout."
  (let ((buffer (car saved)) (dedicated (window-dedicated-p window)))
    (unwind-protect
        (progn
          (set-window-dedicated-p window nil)
          (set-window-buffer window (if (buffer-live-p buffer) buffer
                                      (other-buffer (window-buffer window) t)))
          (when (buffer-live-p buffer)
            (set-window-point window (agent-fleet-display--resolve-position saved 1))
            (set-window-start window (agent-fleet-display--resolve-position saved 2) t)
            (set-window-hscroll window (nth 3 saved))
            (set-window-vscroll window (nth 4 saved) t)
            (set-window-parameter window 'agent-fleet-restore-position saved))
          (when (eq window (selected-window)) (set-buffer (window-buffer window))))
      (set-window-dedicated-p window dedicated))))

(defun agent-fleet-display-window-restoring-p (window)
  "Whether WINDOW has a matching one-time position restoration pending."
  (let ((saved (window-parameter window 'agent-fleet-restore-position)))
    (and saved (eq (car saved) (window-buffer window)))))

(defun agent-fleet-display--restore-after-change (frame)
  "Finish position restoration in FRAME after buffer-change consumers run."
  (dolist (window (window-list frame 'nomini))
    (when-let* ((saved (window-parameter window 'agent-fleet-restore-position)))
      (set-window-parameter window 'agent-fleet-restore-position nil)
      (when (eq (car saved) (window-buffer window))
        (set-window-point window (agent-fleet-display--resolve-position saved 1))
        (set-window-start window (agent-fleet-display--resolve-position saved 2) t)
        (set-window-hscroll window (nth 3 saved))
        (set-window-vscroll window (nth 4 saved) t)))))

(add-hook 'window-state-change-functions #'agent-fleet-display--restore-after-change t)

(defun agent-fleet-display-window-open (buffer &optional context)
  "Show BUFFER in the selected window, retaining its previous view and CONTEXT."
  (let ((window (selected-window)))
    (unless (eq buffer (window-buffer window))
      (unless (agent-fleet-display-window-active-p window)
        (set-window-parameter window 'agent-fleet-return-stack nil))
      (let ((saved (agent-fleet-display--window-save window context)))
        (agent-fleet-display--window-restore
         window (list buffer (with-current-buffer buffer (point)) 1 0 0))
        (set-window-parameter window 'agent-fleet-return-stack
                              (cons (cons buffer saved)
                                    (window-parameter window 'agent-fleet-return-stack)))))
    buffer))

(defun agent-fleet-display-window-quit (&optional window)
  "Restore the preceding review in WINDOW, returning non-nil when handled."
  (let ((window (or window (selected-window))))
    (when (agent-fleet-display-window-active-p window)
      (let ((stack (window-parameter window 'agent-fleet-return-stack)))
        (set-window-parameter window 'agent-fleet-return-stack (cdr stack))
        (agent-fleet-display--window-restore window (cdar stack)))
      t)))

(defun agent-fleet-display-window-call (function)
  "Run presentation FUNCTION, restoring the previous view on failure."
  (if agent-fleet-display--window-calling (funcall function)
    (let* ((agent-fleet-display--window-calling t)
           (window (selected-window))
           (saved (agent-fleet-display--window-save window))
           (stack (window-parameter window 'agent-fleet-return-stack)))
      (condition-case err
          (funcall function)
        ((error quit)
         (when (window-live-p window)
           (set-window-parameter window 'agent-fleet-return-stack stack)
           (agent-fleet-display--window-restore window saved))
         (signal (car err) (cdr err)))))))

(defun agent-fleet-display--quit-restore-window (orig &optional window bury-or-kill)
  "Return from Fleet reviews closed with `quit-window', including Magit.
Pass ordinary windows through to ORIG and honor BURY-OR-KILL."
  (let ((win (or window (selected-window))))
    (if (and (window-live-p win) (agent-fleet-display-window-active-p win))
        (let ((buffer (window-buffer win)))
          (agent-fleet-display-window-quit win)
          (when (buffer-live-p buffer)
            (cond ((eq bury-or-kill 'kill) (kill-buffer buffer))
                  ((memq bury-or-kill '(bury burying)) (bury-buffer-internal buffer)))))
      (funcall orig window bury-or-kill))))

(advice-add 'quit-restore-window :around #'agent-fleet-display--quit-restore-window)

(provide 'agent-fleet-display)
;;; agent-fleet-display.el ends here
