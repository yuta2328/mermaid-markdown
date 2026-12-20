# mermaid-markdown

Show ```` ```mermaid ```` blocks in Markdown buffers as images, right in Emacs.
The buffer text is never changed: each block is only displayed as an image, and you can switch it back to text at any time.
Diagrams are rendered by [mermaid-rs-renderer](https://github.com/1jehuang/mermaid-rs-renderer) (`mmdr`).

## Requirements

- Emacs 30.1 or later

## Examples

![examples/diagrams.md shown with mermaid-markdown-mode](examples/screenshot.png)

## Installation

Install `mermaid-markdown.el`.
If you use `use-package`, you can install by following:

```elisp
(use-package mermaid-markdown
  :vc (:url "https://github.com/yuta2328/mermaid-markdown")
  :hook ((markdown-mode gfm-mode) . mermaid-markdown-mode)
  :config
  (keymap-set mermaid-markdown-mode-map "C-c m" 'mermaid-markdown-command-map))
```

The first time the mode is turned on, if mmdr is not found, Emacs asks how to install it:

## Usage

Open a Markdown file. Every Mermaid block is shown as a diagram, and it is updated as you edit.

To check that it works, open the files in [examples](examples).

With the key binding above:

| Key       | Command                            | What it does                         |
|-----------|------------------------------------|--------------------------------------|
| `C-c m t` | `mermaid-markdown-toggle-at-point` | Switch the block at point text/image |
| `C-c m T` | `mermaid-markdown-toggle-buffer`   | Switch all blocks text/image         |
| `C-c m r` | `mermaid-markdown-refresh`         | Render again (`C-u` to skip cache)   |
| `C-c m o` | `mermaid-markdown-open-image`      | Open the image in another window     |

If a diagram is too small to read, press `C-c m o`.
In the opened window, `i +` / `i -` zoom in and out, `s w` fits the image to the window width, and the arrow keys scroll.

`M-x mermaid-markdown-clear-cache` deletes the cached images.

If a diagram has an error, the block stays as text and the error is shown in the echo area (or in the `*mermaid-markdown-errors*` buffer).
