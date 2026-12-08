;;; emacs-setup.el --- Pakete der Config im Batch einrichten  -*- lexical-binding: t; -*-

;; Wird von emacs-setup.sh aufgerufen, nicht von Hand:
;;
;;   emacs --batch -l emacs-setup.el
;;
;; Lädt ~/.config/emacs/init.el Form für Form. use-package installiert dabei
;; fehlende ELPA-Pakete (:ensure, :vc). Danach werden fehlende
;; Tree-sitter-Grammatiken gebaut. Sind .elc-Dateien in elpa/ mit einer
;; anderen Emacs-Version kompiliert als dieser, werden alle Pakete neu
;; kompiliert. Geprüft wird am Ergebnis, nicht daran, ob gerade gebaut
;; wurde: So ist es egal, ob Emacs per emacs-setup.sh, build-emacs.sh oder
;; anders auf diese Version kam.
;;
;; Form für Form, damit ein Fehler (z. B. etwas, das eine grafische
;; Oberfläche braucht) nicht den Rest der Config und damit weitere
;; Paketinstallationen verhindert.

;;; Code:

(setq command-line-args-left nil)

(setq user-emacs-directory (expand-file-name "~/.config/emacs/"))

;; Nebenwirkungen vermeiden: Kein Server (ein laufendes Emacs hat ihn
;; schon), kein Speichern von recentf, savehist usw. beim Beenden.
(advice-add 'server-start :override #'ignore)
;; pdf-tools fragt beim Laden, ob es epdfinfo bauen soll. Das erledigt
;; emacs-setup.sh danach selbst (autobuild ohne apt).
(advice-add 'pdf-tools-install :override #'ignore)

(defun emacs-setup--init-laden (datei)
  "DATEI Form für Form auswerten, Fehler melden statt abbrechen.
Gibt die Zahl der Fehler zurück."
  (let ((fehler 0)
        (load-file-name datei)
        (load-true-file-name datei))
    (with-temp-buffer
      (insert-file-contents datei)
      (goto-char (point-min))
      (condition-case nil
          (while t
            (let ((form (read (current-buffer))))
              (condition-case err
                  (eval form t)
                (error
                 (setq fehler (1+ fehler))
                 (message "!! Fehler in %s: %s"
                          (truncate-string-to-width (prin1-to-string form) 70 nil nil "…")
                          (error-message-string err))))))
        (end-of-file nil)))
    fehler))

(defun emacs-setup--grammatik-fehler (sprache)
  "Lädt die Grammatik SPRACHE in einem frischen Emacs. nil wenn ok, sonst der Grund.
Ein eigener Prozess ist nötig: Hat dieses Emacs eine alte Fassung der
Bibliothek schon geladen, liefert ein erneutes Laden über denselben Pfad
weiter die alte, auch wenn die Datei inzwischen ersetzt ist."
  (with-temp-buffer
    (let ((status
           (call-process
            (expand-file-name invocation-name invocation-directory) nil t nil
            "-Q" "--batch" "--eval"
            (format "(progn (require 'treesit)
                       (setq treesit-extra-load-path (list %S))
                       (let ((ok (treesit-language-available-p '%s t)))
                         (unless (car ok) (princ (nth 2 ok)) (kill-emacs 1))))"
                    (expand-file-name "tree-sitter" user-emacs-directory) sprache))))
      (unless (eql status 0)
        (string-trim (buffer-string))))))

(defun emacs-setup--veraltete-elc ()
  "Liste der .elc in `package-user-dir', die nicht mit dieser Emacs-Version kompiliert sind.
Jede .elc nennt im Kopf die Version, etwa \";;; in Emacs version 30.1\"."
  (let (veraltet)
    (dolist (elc (directory-files-recursively package-user-dir "\\.elc\\'"))
      (with-temp-buffer
        (insert-file-contents-literally elc nil 0 512)
        (unless (and (re-search-forward "in Emacs version \\([0-9.]+\\)" nil t)
                     (equal (match-string 1) emacs-version))
          (push elc veraltet))))
    veraltet))

(let ((fehler 0))
  (message "==> init.el laden, fehlende Pakete installieren")
  (setq fehler (emacs-setup--init-laden
                (expand-file-name "init.el" user-emacs-directory)))

  (when (and (fboundp 'treesit-available-p) (treesit-available-p)
             (boundp 'treesit-language-source-alist))
    (message "==> Tree-sitter-Grammatiken (ABI %s)" (treesit-library-abi-version))
    (dolist (eintrag treesit-language-source-alist)
      (let ((sprache (car eintrag)))
        (unless (treesit-language-available-p sprache)
          (message "    baue %s" sprache)
          (condition-case err
              (progn
                (treesit-install-language-grammar sprache)
                ;; Gebaut heißt nicht ladbar: passt die ABI nicht zur
                ;; libtree-sitter, die Datei wieder löschen (sonst bleibt sie
                ;; liegen und wird nie neu gebaut) und als Fehler melden.
                (let ((grund (emacs-setup--grammatik-fehler sprache)))
                  (when grund
                    (setq fehler (1+ fehler))
                    (message "!! Grammatik %s nicht ladbar: %s" sprache grund)
                    (message "   → Git-Tag in treesit-language-source-alist eintragen (Abschnitt Tree-Sitter)")
                    (dolist (so (file-expand-wildcards
                                 (expand-file-name (format "tree-sitter/libtree-sitter-%s.*" sprache)
                                                   user-emacs-directory)))
                      (delete-file so)))))
            (error
             (setq fehler (1+ fehler))
             (message "!! Grammatik %s: %s" sprache (error-message-string err))))))))

  ;; Nach dem Laden der Config prüfen: frisch installierte Pakete sind
  ;; dann schon mit dieser Version kompiliert und zählen nicht mit.
  (let ((veraltet (emacs-setup--veraltete-elc)))
    (if (null veraltet)
        (message "==> Pakete sind mit Emacs %s kompiliert" emacs-version)
      (message "==> %d .elc nicht mit Emacs %s kompiliert (z. B. %s), kompiliere alle Pakete neu"
               (length veraltet) emacs-version
               (file-relative-name (car veraltet) package-user-dir))
      (package-recompile-all)
      (let ((rest (emacs-setup--veraltete-elc)))
        (when rest
          (setq fehler (1+ fehler))
          (message "!! %d .elc ließen sich nicht neu kompilieren, z. B. %s"
                   (length rest) (file-relative-name (car rest) package-user-dir))))))

  (message "==> fertig, %d Fehler" fehler)
  (setq kill-emacs-hook nil)
  (kill-emacs (if (zerop fehler) 0 3)))

;;; emacs-setup.el ends here
