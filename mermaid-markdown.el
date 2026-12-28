;;; mermaid-markdown.el --- Show Mermaid blocks as images in Markdown buffers -*- lexical-binding: t; -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: multimedia, markdown, tools

;;; Commentary:

;; `mermaid-markdown-mode' replaces each ```mermaid fenced block of a
;; Markdown buffer with an SVG image rendered by mmdr
;; (https://github.com/1jehuang/mermaid-rs-renderer).  The buffer text
;; is never modified: images are shown with overlays.
;;
;; Usage:
;;
;;   (use-package mermaid-markdown
;;     :load-path "~/pro/mermaid-markdown"
;;     :hook ((markdown-mode gfm-mode) . mermaid-markdown-mode)
;;     :config
;;     (keymap-set mermaid-markdown-mode-map "C-c m" 'mermaid-markdown-command-map))
;;
;; If mmdr is not found when the mode is enabled, you are asked whether
;; to install it.  See DESIGN.md for details.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defvar mermaid-markdown-mode)

;;;; Paths

(defconst mermaid-markdown--root (locate-user-emacs-file "mermaid-markdown/")
  "Directory holding the installed mmdr and the image cache.")

(defun mermaid-markdown--bin-dir ()
  "Directory where mmdr is installed by this package."
  (expand-file-name "bin/" mermaid-markdown--root))

(defun mermaid-markdown--cache-dir ()
  "Directory holding rendered SVG files."
  (expand-file-name "cache/" mermaid-markdown--root))

;;;; Installing mmdr
;;
;; Everything that finds or installs mmdr lives in this section.  The
;; mode only calls `mermaid-markdown--ensure-mmdr'.

(defconst mermaid-markdown--mmdr-version "0.3.1"
  "Version of mmdr installed by `mermaid-markdown-install-mmdr'.")

(defconst mermaid-markdown--mmdr-assets
  '(("mmdr-aarch64-apple-darwin.tar.gz"
     . "562d0250cb8588adefe398a23e4bbdf67f242849ea8d888c38268bcc3edf3223")
    ("mmdr-x86_64-apple-darwin.tar.gz"
     . "ad035258822b60ee6bb3c086c3c7325dafe314bfab16a3bb99d692c18fad59cd")
    ("mmdr-aarch64-unknown-linux-gnu.tar.gz"
     . "a74a121a2dd3bc8d30c17c954b3a036e7467a53b21532e889601a26cc6dc39d9")
    ("mmdr-x86_64-unknown-linux-gnu.tar.gz"
     . "e1da47b758769bff21b82a480fad640a3b893a90fc0dc321551486f8b50c7200")
    ("mmdr-aarch64-pc-windows-msvc.zip"
     . "965192bcb95912d22c6d2e7b74db82930949eefbf25c064076353bafa566ac07")
    ("mmdr-x86_64-pc-windows-msvc.zip"
     . "11df20c6a2b22c6dad95a8f0176c5530d4dc9de36ef289653ee9fea13027b14c"))
  "Pre-built mmdr archives of the pinned release and their SHA-256.")

(defconst mermaid-markdown--mmdr-release-url
  "https://github.com/1jehuang/mermaid-rs-renderer/releases/download/v%s/%s"
  "Download URL of a release asset: version, then file name.")

(defvar mermaid-markdown--install-skipped nil
  "Non-nil once the user chose to skip installing mmdr in this session.")

(defvar mermaid-markdown--install-running nil
  "Non-nil while mmdr is being downloaded or built.")

(defvar mermaid-markdown--install-pending-buffers nil
  "Buffers in which to enable the mode once mmdr is installed.")

(defun mermaid-markdown--mmdr-file-name ()
  "File name of the mmdr executable on this system."
  (if (eq system-type 'windows-nt) "mmdr.exe" "mmdr"))

(defun mermaid-markdown--find-mmdr ()
  "Return the mmdr executable to use, or nil.
The copy installed by this package wins over the one on PATH."
  (let ((own (expand-file-name (mermaid-markdown--mmdr-file-name)
                               (mermaid-markdown--bin-dir))))
    (if (file-executable-p own)
        own
      (executable-find "mmdr"))))

(defun mermaid-markdown--platform-asset ()
  "Return the pre-built archive name for this system, or nil."
  (let* ((arch (car (split-string system-configuration "-")))
         (arch (pcase arch
                 ("arm64" "aarch64")
                 ("amd64" "x86_64")
                 (_ arch)))
         (os (pcase system-type
               ('darwin "apple-darwin")
               ('gnu/linux (unless (string-match-p "musl\\|android"
                                                   system-configuration)
                             "unknown-linux-gnu"))
               ('windows-nt "pc-windows-msvc")))
         (name (and os (format "mmdr-%s-%s.%s" arch os
                               (if (eq system-type 'windows-nt)
                                   "zip"
                                 "tar.gz")))))
    (and name (assoc name mermaid-markdown--mmdr-assets) name)))

(defun mermaid-markdown--asset-url (asset)
  "Download URL of ASSET."
  (format mermaid-markdown--mmdr-release-url
          mermaid-markdown--mmdr-version asset))

(defun mermaid-markdown--ask-install-action ()
  "Ask how to install mmdr.  Return ?d, ?c or ?s.
Quitting with \\[keyboard-quit] counts as ?s."
  (let* ((asset (mermaid-markdown--platform-asset))
         (cargo (executable-find "cargo"))
         (choices (append (and asset '(?d)) (and cargo '(?c)) '(?s)))
         (prompt
          (concat
           "mmdr (Mermaid renderer) not found.\n\n"
           (when asset
             (format "  [d] Download pre-built binary (v%s) from:\n      %s\n"
                     mermaid-markdown--mmdr-version
                     (mermaid-markdown--asset-url asset)))
           (when cargo
             "  [c] Build with cargo install\n")
           "  [s] Skip\n\nChoice: ")))
    (condition-case nil
        (read-char-choice prompt choices)
      (quit ?s))))

(defun mermaid-markdown--install-done (ok message)
  "Finish an installation.  OK is non-nil on success; MESSAGE is shown.
On success, enable the mode in the buffers that were waiting for mmdr."
  (setq mermaid-markdown--install-running nil)
  (message "mermaid-markdown: %s" message)
  (let ((buffers mermaid-markdown--install-pending-buffers))
    (setq mermaid-markdown--install-pending-buffers nil)
    (when ok
      (dolist (buffer buffers)
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (mermaid-markdown-mode 1)))))))

(defun mermaid-markdown--download-mmdr ()
  "Download the pre-built mmdr asynchronously and install it."
  (let* ((asset (mermaid-markdown--platform-asset))
         (sha256 (cdr (assoc asset mermaid-markdown--mmdr-assets)))
         (url (mermaid-markdown--asset-url asset)))
    (require 'url)
    (setq mermaid-markdown--install-running t)
    (message "mermaid-markdown: downloading %s..." url)
    (url-retrieve url #'mermaid-markdown--download-complete
                  (list asset sha256) t)))

(defun mermaid-markdown--download-complete (status asset sha256)
  "Install ASSET after checking download STATUS and SHA256."
  (let ((response (current-buffer)))
    (unwind-protect
        (condition-case err
            (progn
              (when-let* ((error (plist-get status :error)))
                (signal (car error) (cdr error)))
              (mermaid-markdown--install-archive response asset sha256)
              (mermaid-markdown--install-done
               t (format "installed mmdr %s in %s"
                         mermaid-markdown--mmdr-version
                         (mermaid-markdown--bin-dir))))
          (error
           (mermaid-markdown--install-done
            nil (format "failed to install mmdr: %s"
                        (error-message-string err)))))
      (kill-buffer response))))

(defun mermaid-markdown--write-archive (response archive asset sha256)
  "Write ASSET from RESPONSE to ARCHIVE after verifying SHA256."
  (with-current-buffer response
    (set-buffer-multibyte nil)
    (goto-char (point-min))
    (unless (re-search-forward "\r?\n\r?\n" nil t)
      (error "Malformed HTTP response"))
    (let ((actual (secure-hash 'sha256 (current-buffer)
                               (point) (point-max))))
      (unless (equal actual sha256)
        (error "SHA-256 mismatch for %s (got %s)" asset actual)))
    (let ((coding-system-for-write 'no-conversion))
      (write-region (point) (point-max) archive nil 'silent))))

(defun mermaid-markdown--install-archive (response asset sha256)
  "Check and unpack the archive in RESPONSE (an HTTP reply buffer).
ASSET is the archive name and SHA256 its expected hash."
  (let ((tmp-dir (make-temp-file "mermaid-markdown-" t))
        (exe (mermaid-markdown--mmdr-file-name)))
    (unwind-protect
        (let ((archive (expand-file-name asset tmp-dir))
              (unpacked (expand-file-name "unpacked/" tmp-dir)))
          (mermaid-markdown--write-archive response archive asset sha256)
          (make-directory unpacked)
          (unless (eq 0 (call-process "tar" nil nil nil
                                      "-xf" archive "-C" unpacked))
            (error "Could not unpack %s with tar" asset))
          (let ((found (expand-file-name exe unpacked)))
            (unless (file-exists-p found)
              (error "%s not found in %s" exe asset))
            (make-directory (mermaid-markdown--bin-dir) t)
            (copy-file found (expand-file-name exe (mermaid-markdown--bin-dir))
                       t)
            (set-file-modes (expand-file-name exe (mermaid-markdown--bin-dir))
                            #o755)))
      (delete-directory tmp-dir t))))

(defun mermaid-markdown--cargo-install-mmdr ()
  "Build and install mmdr with cargo, asynchronously."
  (let ((buffer (get-buffer-create "*mermaid-markdown-install*")))
    (setq mermaid-markdown--install-running t)
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)))
    (display-buffer buffer)
    (make-process
     :name "mermaid-markdown-cargo"
     :buffer buffer
     :command (list "cargo" "install" "mermaid-rs-renderer"
                    "--version" mermaid-markdown--mmdr-version
                    "--locked"
                    "--root" (expand-file-name mermaid-markdown--root))
     :noquery t
     :sentinel
     (lambda (process _event)
       (unless (process-live-p process)
         (if (eq 0 (process-exit-status process))
             (mermaid-markdown--install-done
              t (format "built mmdr %s in %s" mermaid-markdown--mmdr-version
                        (mermaid-markdown--bin-dir)))
           (mermaid-markdown--install-done
            nil "cargo install failed; see *mermaid-markdown-install*")))))
    (message "mermaid-markdown: building mmdr with cargo (this takes a few minutes)...")))

(defun mermaid-markdown--run-install-action (action)
  "Carry out ACTION, a character from `mermaid-markdown--ask-install-action'."
  (pcase action
    (?d (mermaid-markdown--download-mmdr))
    (?c (mermaid-markdown--cargo-install-mmdr))
    (_ (setq mermaid-markdown--install-skipped t)
       (message "mermaid-markdown: mmdr not installed; \
use M-x mermaid-markdown-install-mmdr to install it later"))))

(defun mermaid-markdown--ensure-mmdr (&optional buffer)
  "Return the mmdr executable, asking to install it when missing.
Return nil if mmdr is not available now.  If an installation starts,
the mode is enabled in BUFFER when it finishes."
  (or (mermaid-markdown--find-mmdr)
      (progn
        (when (and buffer (not (memq buffer mermaid-markdown--install-pending-buffers)))
          (push buffer mermaid-markdown--install-pending-buffers))
        (cond
         (mermaid-markdown--install-running
          (message "mermaid-markdown: waiting for mmdr to be installed"))
         ((or noninteractive
              (not (display-graphic-p))
              mermaid-markdown--install-skipped)
          (setq mermaid-markdown--install-pending-buffers
                (delq buffer mermaid-markdown--install-pending-buffers)))
         (t
          (mermaid-markdown--run-install-action
           (mermaid-markdown--ask-install-action))))
        nil)))

;;;###autoload
(defun mermaid-markdown-install-mmdr ()
  "Install mmdr, the program that renders Mermaid diagrams.
Also use this to reinstall it."
  (interactive)
  (if mermaid-markdown--install-running
      (user-error "An installation of mmdr is already running")
    (setq mermaid-markdown--install-skipped nil)
    (mermaid-markdown--run-install-action
     (mermaid-markdown--ask-install-action))))

;;;; Finding blocks

(defconst mermaid-markdown--fence-regexp
  "^\\( \\{0,3\\}\\)\\(`\\{3,\\}\\|~\\{3,\\}\\)\\(.*\\)$"
  "Regexp matching an opening code fence.
Group 1 is the indentation, 2 the fence, 3 the info string.")

(defconst mermaid-markdown--mermaid-info-regexp
  "\\`[ \t]*{?[ \t]*mermaid\\(?:[ \t}].*\\)?\\'"
  "Regexp matching the info string of a Mermaid block.")

(cl-defstruct (mermaid-markdown--block
               (:constructor mermaid-markdown--make-block)
               (:copier nil))
  "A Mermaid block: BEG and END span both fences, SOURCE is the code."
  beg end source)

(defun mermaid-markdown--strip-indent (text indent)
  "Remove up to INDENT leading spaces from each line of TEXT."
  (if (zerop indent)
      text
    (replace-regexp-in-string (format "^ \\{0,%d\\}" indent) "" text)))

(defun mermaid-markdown--read-block ()
  "Consume the matched fence and return a block only for Mermaid."
  (let* ((beg (match-beginning 0))
         (indent (length (match-string 1)))
         (fence (match-string 2))
         (info (match-string 3))
         (backtick (eq (aref fence 0) ?`))
         (close (format "^ \\{0,3\\}%s\\{%d,\\}[ \t]*$"
                        (if backtick "`" "~") (length fence))))
    ;; Skip non-Mermaid fences too, so their contents are never parsed.
    (unless (and backtick (string-search "`" info))
      (forward-line 1)
      (let ((start (point)))
        (when (and (re-search-forward close nil t)
                   (string-match-p mermaid-markdown--mermaid-info-regexp info))
          (mermaid-markdown--make-block
           :beg beg :end (point)
           :source (mermaid-markdown--strip-indent
                    (buffer-substring-no-properties start (line-beginning-position))
                    indent)))))))

(defun mermaid-markdown--find-blocks ()
  "Return the closed Mermaid blocks of the buffer, in order.
Other fenced blocks are skipped as a whole, so a ```mermaid line
inside them is not taken as a block."
  (let (blocks)
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (re-search-forward mermaid-markdown--fence-regexp nil t)
          (when-let* ((block (mermaid-markdown--read-block)))
            (push block blocks)))))
    (nreverse blocks)))

;;;; Overlays

(defun mermaid-markdown--overlays ()
  "Return this package's overlays in the current buffer, in order."
  (sort (cl-remove-if-not (lambda (ov) (overlay-get ov 'mermaid-markdown))
                          (save-restriction
                            (widen)
                            (overlays-in (point-min) (point-max))))
        (lambda (a b) (< (overlay-start a) (overlay-start b)))))

(defun mermaid-markdown--overlay-at-point ()
  "Return the block overlay at point.
Point next to an image sits at its start or its end; both count."
  (cl-find-if (lambda (ov) (overlay-get ov 'mermaid-markdown))
              (overlays-in (max (point-min) (1- (point)))
                           (min (point-max) (1+ (point))))))

(defun mermaid-markdown--make-overlay (block)
  "Create the overlay for BLOCK, in text state."
  (let ((ov (make-overlay (mermaid-markdown--block-beg block)
                          (mermaid-markdown--block-end block)
                          nil t nil)))
    (overlay-put ov 'mermaid-markdown t)
    (overlay-put ov 'evaporate t)
    (overlay-put ov 'mermaid-markdown-state 'text)
    ov))

(defun mermaid-markdown--delete-overlay (ov)
  "Stop rendering for OV and delete it."
  (mermaid-markdown--cancel ov)
  (mermaid-markdown--clear-image ov)
  (delete-overlay ov))

;;;; Display

(defun mermaid-markdown--theme ()
  "Return the mmdr theme matching the background of the current buffer."
  (let* ((window (get-buffer-window (current-buffer) t))
         (frame (if window (window-frame window) (selected-frame))))
    (if (eq (frame-parameter frame 'background-mode) 'dark) "dark" "default")))

(defun mermaid-markdown--clear-image (ov)
  "Remove the display rows belonging to OV."
  (mapc #'delete-overlay (overlay-get ov 'mermaid-markdown-rows))
  (overlay-put ov 'mermaid-markdown-rows nil)
  (overlay-put ov 'mermaid-markdown-file nil))

(defun mermaid-markdown--display-overlay (beg end display)
  "Replace BEG through END with DISPLAY until the text is deleted."
  (let ((ov (make-overlay beg end nil t)))
    (overlay-put ov 'evaporate t)
    (overlay-put ov 'display display)
    ov))

(defun mermaid-markdown--image-rows (ov image)
  "Give each slice of IMAGE a separate window start position in OV."
  (let* ((beg (overlay-start ov))
         (end (overlay-end ov))
         (height (cdr (image-size image t)))
         ;; A slice and its newline need distinct buffer positions.
         (count (min (ceiling (- end beg) 2)
                     (max 1 (floor height (* 2 (frame-char-height))))))
         ;; Keep the final slice flush with the preceding row.
         (image (if (= count 1) image (append image '(:ascent center))))
         (newline (propertize "\n" 'line-height t))
         rows)
    (dotimes (i count)
      (let* ((last (= (1+ i) count))
             (top (/ (* i height) count))
             (bottom (/ (* (1+ i) height) count))
             (pos (+ beg (* 2 i)))
             (slice `((slice 0 ,top 1.0 ,(- bottom top)) ,image)))
        (push (mermaid-markdown--display-overlay
               pos (if last end (1+ pos)) slice)
              rows)
        (unless last
          (push (mermaid-markdown--display-overlay (1+ pos) (+ pos 2) newline)
                rows))))
    (nreverse rows)))

(defun mermaid-markdown--show-image (ov file)
  "Show the image FILE in place of OV."
  (mermaid-markdown--clear-image ov)
  (overlay-put ov 'mermaid-markdown-rows
               (mermaid-markdown--image-rows ov (create-image file 'svg)))
  (overlay-put ov 'mermaid-markdown-file file)
  (overlay-put ov 'mermaid-markdown-state 'image)
  (force-mode-line-update))

(defun mermaid-markdown--show-text (ov)
  "Show the source text of OV."
  (overlay-put ov 'mermaid-markdown-state 'text)
  (mermaid-markdown--clear-image ov)
  (force-mode-line-update))

;;;; Rendering

(defvar mermaid-markdown--queue nil
  "Overlays waiting to be rendered, oldest first.")

(defvar mermaid-markdown--process nil
  "The running mmdr process, or nil.")

(defvar mermaid-markdown--failures nil
  "Failures since the queue last became empty: (BUFFER LINE MESSAGE).")

(defvar mermaid-markdown--mmdr-version-cache nil
  "Cons of an mmdr path and the output of its --version.")

(defconst mermaid-markdown--errors-buffer "*mermaid-markdown-errors*"
  "Buffer collecting the full error output of mmdr.")

(defun mermaid-markdown--mmdr-version (mmdr)
  "Return the version string of MMDR, computed once per path."
  (unless (equal (car mermaid-markdown--mmdr-version-cache) mmdr)
    (setq mermaid-markdown--mmdr-version-cache
          (cons mmdr (string-trim
                      (with-output-to-string
                        (call-process mmdr nil standard-output nil
                                      "--version"))))))
  (cdr mermaid-markdown--mmdr-version-cache))

(defun mermaid-markdown--cache-file (source mmdr theme)
  "Return the cache file for SOURCE rendered by MMDR with THEME."
  (expand-file-name
   (concat (secure-hash 'sha1 (format "%s\0%s\0%s"
                                      (mermaid-markdown--mmdr-version mmdr)
                                      theme source))
           ".svg")
   (mermaid-markdown--cache-dir)))

(defun mermaid-markdown--theme-config ()
  "Return the mmdr config file that makes the background transparent."
  (let ((file (expand-file-name "theme.json" (mermaid-markdown--cache-dir))))
    (unless (file-exists-p file)
      (make-directory (mermaid-markdown--cache-dir) t)
      (with-temp-file file
        (insert "{\"themeVariables\": {\"background\": \"transparent\"}}\n")))
    file))

(defun mermaid-markdown--usable-file-p (file)
  "Return non-nil if FILE exists and is not empty."
  (and (file-exists-p file)
       (> (file-attribute-size (file-attributes file)) 0)))

(defun mermaid-markdown--render (ov &optional force)
  "Show OV as an image, rendering it unless cached.
With FORCE, render even if a cached image exists."
  (let* ((mmdr (mermaid-markdown--find-mmdr))
         (source (overlay-get ov 'mermaid-markdown-source))
         (file (and mmdr (mermaid-markdown--cache-file
                          source mmdr (mermaid-markdown--theme)))))
    (cond
     ((not mmdr)
      (message "mermaid-markdown: mmdr not found; M-x mermaid-markdown-install-mmdr"))
     ((and (not force) (mermaid-markdown--usable-file-p file))
      (mermaid-markdown--cancel ov)
      (mermaid-markdown--show-image ov file))
     (t
      (mermaid-markdown--cancel ov)
      (overlay-put ov 'mermaid-markdown-state 'rendering)
      (setq mermaid-markdown--queue (append mermaid-markdown--queue (list ov)))
      (force-mode-line-update)
      (mermaid-markdown--run-queue)))))

(defun mermaid-markdown--cancel (ov)
  "Remove OV from the queue and stop its running mmdr, if any."
  (setq mermaid-markdown--queue (delq ov mermaid-markdown--queue))
  (when (and mermaid-markdown--process
             (eq (process-get mermaid-markdown--process 'overlay) ov))
    (process-put mermaid-markdown--process 'cancelled t)
    (delete-process mermaid-markdown--process)))

(defun mermaid-markdown--rendering-p (ov)
  "Return non-nil if OV still expects a render result."
  (and (overlay-buffer ov)
       (eq (overlay-get ov 'mermaid-markdown-state) 'rendering)))

(defun mermaid-markdown--run-queue ()
  "Start mmdr for the next queued overlay, unless one is running."
  (unless (process-live-p mermaid-markdown--process)
    (setq mermaid-markdown--process nil)
    (let ((ov (cl-loop while mermaid-markdown--queue
                       for next = (pop mermaid-markdown--queue)
                       when (mermaid-markdown--rendering-p next) return next)))
      (if ov
          (with-current-buffer (overlay-buffer ov)
            (mermaid-markdown--start-process ov))
        (mermaid-markdown--report-failures)))))

(defun mermaid-markdown--start-process (ov)
  "Run mmdr for OV in the current buffer."
  (let* ((mmdr (mermaid-markdown--find-mmdr))
         (source (overlay-get ov 'mermaid-markdown-source))
         (theme (mermaid-markdown--theme))
         (file (mermaid-markdown--cache-file source mmdr theme))
         (tmp (progn (make-directory (mermaid-markdown--cache-dir) t)
                     (make-temp-file
                      (expand-file-name "tmp-" (mermaid-markdown--cache-dir))
                      nil ".svg")))
         (process
          (make-process
           :name "mermaid-markdown-mmdr"
           :buffer (generate-new-buffer " *mermaid-markdown-mmdr*")
           :command (list mmdr "-i" "-" "-o" tmp "-e" "svg" "-t" theme
                          "-c" (mermaid-markdown--theme-config))
           :connection-type 'pipe
           :coding 'utf-8-unix
           :noquery t
           :sentinel #'mermaid-markdown--sentinel)))
    (process-put process 'overlay ov)
    (process-put process 'source source)
    (process-put process 'file file)
    (process-put process 'tmp tmp)
    (setq mermaid-markdown--process process)
    (process-send-string process source)
    (process-send-eof process)))

(defun mermaid-markdown--cache-result (process)
  "Cache a successful render from PROCESS and return its file name."
  (let ((tmp (process-get process 'tmp))
        (file (process-get process 'file)))
    (if (and (eq (process-status process) 'exit)
             (zerop (process-exit-status process))
             (mermaid-markdown--usable-file-p tmp))
        (progn
          (rename-file tmp file t)
          (clear-image-cache file)
          file)
      (when (file-exists-p tmp) (delete-file tmp))
      nil)))

(defun mermaid-markdown--finish-render (process ov output)
  "Apply PROCESS result or error OUTPUT only if OV still wants it."
  (let ((file (mermaid-markdown--cache-result process)))
    (when (and (not (process-get process 'cancelled))
               (mermaid-markdown--rendering-p ov)
               (equal (overlay-get ov 'mermaid-markdown-source)
                      (process-get process 'source)))
      (with-current-buffer (overlay-buffer ov)
        (if file
            (mermaid-markdown--show-image ov file)
          (mermaid-markdown--show-text ov)
          (mermaid-markdown--record-failure ov output))))))

(defun mermaid-markdown--sentinel (process _event)
  "Handle the end of the mmdr PROCESS."
  (unless (process-live-p process)
    (let* ((ov (process-get process 'overlay))
           (output (with-current-buffer (process-buffer process)
                     (string-trim (buffer-string)))))
      (kill-buffer (process-buffer process))
      (when (eq process mermaid-markdown--process)
        (setq mermaid-markdown--process nil))
      (unwind-protect
          (mermaid-markdown--finish-render process ov output)
        (mermaid-markdown--run-queue)))))

(defun mermaid-markdown--record-failure (ov output)
  "Remember that OV failed to render with error OUTPUT."
  (let ((line (line-number-at-pos (overlay-start ov) t))
        (summary (string-remove-prefix
                  "error: " (or (car (split-string output "\n" t))
                                "unknown error"))))
    (push (list (current-buffer) line summary) mermaid-markdown--failures)
    (with-current-buffer (get-buffer-create mermaid-markdown--errors-buffer)
      (goto-char (point-max))
      (insert (format "[%s] %s:%d\n%s\n\n"
                      (format-time-string "%F %T")
                      (buffer-name (overlay-buffer ov)) line output)))))

(defun mermaid-markdown--report-failures ()
  "Show the failures collected while the queue was running, in one line."
  (when mermaid-markdown--failures
    (let ((failures (nreverse mermaid-markdown--failures)))
      (setq mermaid-markdown--failures nil)
      (if (cdr failures)
          (message "mermaid-markdown: %d diagrams failed (lines %s); see %s"
                   (length failures)
                   (mapconcat (lambda (f) (number-to-string (nth 1 f)))
                              failures ", ")
                   mermaid-markdown--errors-buffer)
        (message "mermaid-markdown: line %d: %s"
                 (nth 1 (car failures)) (nth 2 (car failures)))))))

;;;; Following edits

(defvar-local mermaid-markdown--sync-timer nil
  "Idle timer that re-syncs the overlays after an edit.")

(defvar-local mermaid-markdown--editing nil
  "Changed block waiting for point to leave before rendering.")

(defun mermaid-markdown--inside-p (ov)
  "Return non-nil when point is inside OV."
  (and (overlay-buffer ov)
       (<= (overlay-start ov) (point))
       (< (point) (overlay-end ov))))

(defun mermaid-markdown--finish-edit ()
  "Render the pending block once point leaves it."
  (when (and mermaid-markdown--editing
             (not mermaid-markdown--sync-timer)
             (not (mermaid-markdown--inside-p mermaid-markdown--editing)))
    (mermaid-markdown--sync)))

(defun mermaid-markdown--update-block (ov block action editing)
  "Update OV for BLOCK according to ACTION and previous EDITING overlay."
  (let ((source (mermaid-markdown--block-source block)))
    (when (or (eq ov editing)
              (not (equal source (overlay-get ov 'mermaid-markdown-source))))
      (mermaid-markdown--cancel ov)
      (mermaid-markdown--show-text ov)
      (overlay-put ov 'mermaid-markdown-source source)
      (cond
       ((eq action 'manual))
       ((and (not action) (mermaid-markdown--inside-p ov))
        (setq mermaid-markdown--editing ov))
       (t (mermaid-markdown--render ov))))))

(defun mermaid-markdown--sync (&optional action)
  "Reconcile overlays with blocks, deferring edits at point.
ACTION may be `save' to include point or `manual' to skip rendering."
  (let ((old (make-hash-table :test #'equal))
        (editing mermaid-markdown--editing))
    (setq mermaid-markdown--editing nil)
    (dolist (ov (mermaid-markdown--overlays))
      (puthash (cons (overlay-start ov) (overlay-end ov)) ov old))
    (dolist (block (mermaid-markdown--find-blocks))
      (let* ((key (cons (mermaid-markdown--block-beg block)
                        (mermaid-markdown--block-end block)))
             (ov (or (gethash key old) (mermaid-markdown--make-overlay block))))
        (remhash key old)
        (mermaid-markdown--update-block ov block action editing)))
    (maphash (lambda (_ ov) (mermaid-markdown--delete-overlay ov)) old)))

(defun mermaid-markdown--after-save ()
  "Flush pending edits on save."
  (mermaid-markdown--sync 'save))

(defun mermaid-markdown--after-change (_beg _end _len)
  "Schedule a re-sync of the current buffer after an edit."
  (when (timerp mermaid-markdown--sync-timer)
    (cancel-timer mermaid-markdown--sync-timer))
  (setq mermaid-markdown--sync-timer
        (run-with-idle-timer 0.5 nil #'mermaid-markdown--sync-buffer
                             (current-buffer))))

(defun mermaid-markdown--sync-buffer (buffer)
  "Re-sync BUFFER, if it still shows Mermaid images."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq mermaid-markdown--sync-timer nil)
      (when mermaid-markdown-mode
        (mermaid-markdown--sync)))))

(defun mermaid-markdown--theme-changed (&rest _)
  "Re-render images whose theme no longer matches the background."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when mermaid-markdown-mode
        (dolist (ov (mermaid-markdown--overlays))
          (when (eq (overlay-get ov 'mermaid-markdown-state) 'image)
            (mermaid-markdown--render ov)))))))

;;;; Commands

(defun mermaid-markdown--overlay-at-point-or-error ()
  "Return the block overlay at point, or signal a `user-error'."
  (or (mermaid-markdown--overlay-at-point)
      (user-error "No Mermaid block at point")))

(defun mermaid-markdown-toggle-at-point ()
  "Switch the Mermaid block at point between text and image."
  (interactive)
  ;; Pick up edits made since the last sync first.
  (mermaid-markdown--sync)
  (let ((ov (mermaid-markdown--overlay-at-point-or-error)))
    (setq mermaid-markdown--editing nil)
    (if (eq (overlay-get ov 'mermaid-markdown-state) 'text)
        (mermaid-markdown--render ov)
      (mermaid-markdown--cancel ov)
      (mermaid-markdown--show-text ov))))

(defun mermaid-markdown-toggle-buffer ()
  "Switch all Mermaid blocks of the buffer between text and image.
If any block shows an image, show all as text; otherwise render all."
  (interactive)
  (mermaid-markdown--sync 'manual)
  (let ((overlays (mermaid-markdown--overlays)))
    (if (cl-some (lambda (ov) (not (eq (overlay-get ov 'mermaid-markdown-state)
                                       'text)))
                 overlays)
        (dolist (ov overlays)
          (mermaid-markdown--cancel ov)
          (mermaid-markdown--show-text ov))
      (mapc #'mermaid-markdown--render overlays))))

(defun mermaid-markdown-open-image ()
  "Open the image of the Mermaid block at point in another window.
The image is shown in `image-mode', where it can be zoomed and scrolled."
  (interactive)
  (mermaid-markdown--sync)
  (let ((ov (mermaid-markdown--overlay-at-point-or-error)))
    (unless (eq (overlay-get ov 'mermaid-markdown-state) 'image)
      (user-error "This block is not shown as an image"))
    (find-file-other-window (overlay-get ov 'mermaid-markdown-file))))

(defun mermaid-markdown-refresh (&optional force)
  "Render all Mermaid blocks of the buffer again.
With prefix argument FORCE, do not use cached images."
  (interactive "P")
  (mermaid-markdown--sync 'manual)
  (dolist (ov (mermaid-markdown--overlays))
    (mermaid-markdown--render ov force)))

(defun mermaid-markdown-clear-cache ()
  "Delete all cached images."
  (interactive)
  (dolist (file (directory-files (mermaid-markdown--cache-dir) t "\\.svg\\'"))
    (delete-file file))
  (clear-image-cache)
  (message "mermaid-markdown: cache cleared"))

;;;; Mode

(defvar-keymap mermaid-markdown-command-map
  :doc "Commands of `mermaid-markdown-mode'.  Bind it to a prefix key."
  :prefix 'mermaid-markdown-command-map
  "t" #'mermaid-markdown-toggle-at-point
  "T" #'mermaid-markdown-toggle-buffer
  "o" #'mermaid-markdown-open-image
  "r" #'mermaid-markdown-refresh)

(defvar-keymap mermaid-markdown-mode-map
  :doc "Keymap of `mermaid-markdown-mode'.  Empty by default.")

(defun mermaid-markdown--lighter ()
  "Mode line lighter: the number of blocks being rendered, if any."
  (let ((n (cl-count-if (lambda (ov) (eq (overlay-get ov 'mermaid-markdown-state)
                                         'rendering))
                        (mermaid-markdown--overlays))))
    (if (zerop n) " Mermaid" (format " Mermaid[%d]" n))))

(defun mermaid-markdown--cleanup ()
  "Delete the overlays and the timer of the current buffer."
  (when (timerp mermaid-markdown--sync-timer)
    (cancel-timer mermaid-markdown--sync-timer))
  (setq mermaid-markdown--sync-timer nil)
  (setq mermaid-markdown--editing nil)
  (mapc #'mermaid-markdown--delete-overlay (mermaid-markdown--overlays)))

(defconst mermaid-markdown--local-hooks
  '((after-save-hook . mermaid-markdown--after-save)
    (post-command-hook . mermaid-markdown--finish-edit)
    (after-change-functions . mermaid-markdown--after-change)
    (kill-buffer-hook . mermaid-markdown--cleanup)
    (change-major-mode-hook . mermaid-markdown--cleanup))
  "Buffer-local hooks active while Mermaid diagrams are enabled.")

(defun mermaid-markdown--enable ()
  "Set up `mermaid-markdown-mode' in the current buffer.
Return nil if the mode cannot be used here."
  (cond
   ((not (or (display-graphic-p) (daemonp)))
    (message "mermaid-markdown: images need a graphical display")
    nil)
   ((not (image-type-available-p 'svg))
    (message "mermaid-markdown: this Emacs cannot display SVG")
    nil)
   ((not (mermaid-markdown--ensure-mmdr (current-buffer)))
    nil)
   (t
    ;; `revert-buffer' keeps overlays of unchanged text: start afresh.
    (mermaid-markdown--cleanup)
    (dolist (hook mermaid-markdown--local-hooks)
      (add-hook (car hook) (cdr hook) nil t))
    (add-hook 'enable-theme-functions #'mermaid-markdown--theme-changed)
    (add-hook 'disable-theme-functions #'mermaid-markdown--theme-changed)
    (mermaid-markdown--sync 'save)
    t)))

(defun mermaid-markdown--disable ()
  "Tear down `mermaid-markdown-mode' in the current buffer."
  (mermaid-markdown--cleanup)
  (dolist (hook mermaid-markdown--local-hooks)
    (remove-hook (car hook) (cdr hook) t)))

;;;###autoload
(define-minor-mode mermaid-markdown-mode
  "Show Mermaid code blocks of a Markdown buffer as images.
Each ```mermaid block is replaced on screen by the diagram rendered
with mmdr.  Use `mermaid-markdown-toggle-at-point' to see and edit
the source of a block.

\\{mermaid-markdown-command-map}"
  :lighter (:eval (mermaid-markdown--lighter))
  :keymap mermaid-markdown-mode-map
  (if mermaid-markdown-mode
      (unless (mermaid-markdown--enable)
        (setq mermaid-markdown-mode nil))
    (mermaid-markdown--disable)))

(provide 'mermaid-markdown)
;;; mermaid-markdown.el ends here
