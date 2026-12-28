;;; mermaid-markdown-test.el --- Display and edit tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'mermaid-markdown)

(ert-deftest mermaid-markdown-scan-fences ()
  (with-temp-buffer
    (insert "~~~~markdown\n~~~mermaid\nhidden\n~~~\n~~~~\n"
            "  ~~~mermaid\n  visible\n  ~~~\n"
            "~~~mermaid\nunfinished\n")
    (should (equal (mapcar #'mermaid-markdown--block-source
                           (mermaid-markdown--find-blocks))
                   '("visible\n")))))

(ert-deftest mermaid-markdown-ignore-stale-render ()
  (with-temp-buffer
    (let ((ov (make-overlay 1 1))
          (process (make-pipe-process :name "mermaid-test" :noquery t))
          shown)
      (unwind-protect
          (cl-letf (((symbol-function 'mermaid-markdown--cache-result)
                     (lambda (_) "diagram.svg"))
                    ((symbol-function 'mermaid-markdown--show-image)
                     (lambda (_ file) (setq shown file))))
            (overlay-put ov 'mermaid-markdown-state 'rendering)
            (overlay-put ov 'mermaid-markdown-source "new")
            (process-put process 'source "old")
            (mermaid-markdown--finish-render process ov "")
            (should-not shown)
            (process-put process 'source "new")
            (mermaid-markdown--finish-render process ov "")
            (should (equal shown "diagram.svg")))
        (delete-process process)))))

(ert-deftest mermaid-markdown-edit-cycle ()
  (with-temp-buffer
    (let (renders)
      (cl-letf (((symbol-function 'mermaid-markdown--render)
                 (lambda (ov)
                   (push (overlay-get ov 'mermaid-markdown-source) renders)
                   (overlay-put ov 'mermaid-markdown-state 'image))))
        (insert "~~~mermaid\nA\n~~~\n")
        (mermaid-markdown--sync)
        (goto-char 12)
        (mermaid-markdown-toggle-at-point)
        (insert "B")
        (mermaid-markdown--sync)
        (should (equal renders '("A\n")))
        (goto-char (point-max))
        (mermaid-markdown--finish-edit)
        (should (equal (car renders) "BA\n"))
        (goto-char 12)
        (insert "C")
        (mermaid-markdown--after-save)
        (mermaid-markdown--sync)
        (should (equal renders '("CBA\n" "BA\n" "A\n")))))))

(ert-deftest mermaid-markdown-save-new-block ()
  (skip-unless (and (display-graphic-p) (image-type-available-p 'svg)))
  (with-temp-buffer
    (let (rendered)
      (cl-letf (((symbol-function 'mermaid-markdown--ensure-mmdr) #'identity)
                ((symbol-function 'mermaid-markdown--render)
                 (lambda (ov) (setq rendered (overlay-get ov 'mermaid-markdown-source)))))
        (mermaid-markdown-mode 1)
        (insert "~~~mermaid\nA\n~~~\n")
        (should (timerp mermaid-markdown--sync-timer))
        (run-hooks 'after-save-hook)
        (should (equal rendered "A\n"))
        (mermaid-markdown-mode -1)
        (should-not mermaid-markdown--sync-timer)
        (should-not (memq #'mermaid-markdown--after-save after-save-hook))))))

(ert-deftest mermaid-markdown-scroll-image ()
  (skip-unless (and (display-graphic-p) (image-type-available-p 'svg)))
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (insert "~~~mermaid\n" (make-string 200 ?A) "\n~~~\n" (make-string 100 ?\n))
      (goto-char 1)
      (mermaid-markdown--sync 'manual)
      (let* ((ov (car (mermaid-markdown--overlays)))
             (svg "<svg xmlns='http://www.w3.org/2000/svg' width='50' height='3000'/>")
             (image (create-image svg 'svg t)))
        (overlay-put ov 'mermaid-markdown-rows
                     (mermaid-markdown--image-rows ov image))
        (redisplay t)
        (dotimes (_ 4)
          (let ((start (window-start)))
            (scroll-up 1)
            (redisplay t)
            (should (< start (window-start) (overlay-end ov)))))
        (mermaid-markdown--cleanup)
        (should-not (overlays-in (point-min) (point-max)))))))

;;; mermaid-markdown-test.el ends here
