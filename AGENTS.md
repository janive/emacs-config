# Hinweise für KI-Assistenten (Claude u. a.)

Dieses Repo enthält meine literate Emacs-Konfiguration und die Scripts, mit denen
ich Emacs unter Debian selbst baue und Rechner einrichte. Bitte auf Deutsch antworten.

## Dateien

- `emacs_config.org`: die Konfiguration. **Für die Konfiguration nur diese Datei bearbeiten**,
  nie `init.el`. `init.el` wird daraus getangelt und ist nicht im Repo.
  `~/.config/emacs/` enthält Links auf die Dateien hier.
- `EMAIL.org`: Bedienung und Fehlersuche für Mail und Kontakte.
- Einrichtung unter Debian/LMDE. Zwei Anleitungen, bei Änderungen an den Scripts
  beide mitziehen:
  - **Installationshandbuch** (für mich, Schritt für Schritt):
    `~/emacs/org-roam/20261101082609-emacs_einrichtung.org`
    („Emacs-Installationshandbuch“, ID `40dc05d1-9792-4e9f-8212-e63e37161ce8`,
    Repo `~/emacs`). Enthält auch die Tabelle der Rechner mit Emacs-Stand.
  - `EMACS-BUILD.org` hier im Repo: technische Details der Scripts.
  - `emacs-setup.sh install|update`: ganzer Rechner (Pakete, Repos, Build,
    Tangeln, Links, ELPA-Pakete, Aporetic), nutzt `emacs-setup.el`.
  - `build-emacs.sh`: nur Emacs bauen (signierter GNU-Tarball nach `~/.local`).
  - `EMACS_VERSION`: Soll-Version für alle Rechner.
  - `debian-pakete.txt`: Debian-Pakete der Config. Braucht die Config ein neues
    externes Programm, dort eintragen (und im Abschnitt „Benötigte externe
    Pakete / Schriften“ erwähnen, falls es nicht aus Debian kommt).
  - Die Scripts nur auf ausdrücklichen Wunsch ausführen (sudo/apt, langer Build).
    Zum Testen `-n` oder ein Test-HOME im Scratch-Ordner nutzen.
  - `~/emacs` wird per Synology Drive zwischen den Rechnern synchronisiert. Git
    ist dort **nur auf einem Rechner** angeschlossen (welcher: `AGENTS.local.md`)
    und dient nur der Versionierung, nicht dem Abgleich. Auf den anderen
    Rechnern in `~/emacs` nie klonen, nie pullen. Das Script fasst die
    Git-Verwaltung von `~/emacs` bei Drive nicht an.
- **Handbuch:** `~/emacs/org-roam/20261127134716-jans_emacs_handbuch.org`
  („Jans Emacs-Handbuch“, ID `29abf5fd-39b3-4b74-ab12-c1a168b8f8e1`). Es liegt
  im Repo `~/emacs` (Org-Daten, Branch `main`), nicht hier.
- Weitere Handbücher in `~/emacs/org-roam/`: Elfeed-Handbuch, YubiKey-Handbuch.
- `~/emacs/emacs_config_work.org`: Arbeitskonfiguration (Windows, CRLF-Zeilenenden),
  nicht versioniert. Nur auf ausdrücklichen Wunsch ändern, CRLF erhalten.

## Bei jeder Änderung an der Konfiguration

1. Code in `emacs_config.org` im passenden Abschnitt ergänzen, möglichst im
   use-package-Stil. Kommentare und Erklärtext auf Deutsch, sie beantworten
   „warum ist das so eingestellt“.
2. Neue Abschnitte im Inhaltsverzeichnis (`* Inhaltsverzeichnis :TOC:`) nachtragen,
   dort stehen nur die Ebenen 1 und 2.
3. Unter `* History` einen Eintrag ergänzen (Überschrift `** JJJJ-MM-TT`,
   gibt es das Datum schon, dort anhängen).
4. **Handbuch pflegen:** Ändert sich etwas an der Bedienung (Tasten, Abläufe,
   Capture-Vorlagen, neue oder entfernte Funktionen), den passenden Abschnitt im
   Handbuch anpassen. Neue Bereiche bekommen einen Abschnitt mit Verweis auf den
   Config-Abschnitt: `[[file:~/git/emacs_config/emacs_config.org::*Überschrift][Name]]`.
   Die Überschrift muss in der Config genau so (und nur einmal) vorkommen.
   Wird eine Überschrift in der Config umbenannt, die Verweise im Handbuch mitziehen.
   Betrifft es Mail, auch `EMAIL.org` anpassen, bei Elfeed das Elfeed-Handbuch,
   bei Einrichtung, Build oder Update das Installationshandbuch und `EMACS-BUILD.org`.
5. Tangeln und testen:
   `emacs -Q --batch --eval '(progn (require (quote org)) (setq org-confirm-babel-evaluate nil) (org-babel-tangle-file "emacs_config.org"))' < /dev/null`
   im Hauptordner des Repos. Ohne `org-confirm-babel-evaluate nil` fragt Org beim
   noweb-Block `privat` (liest die Mail-Adresse aus `privat.el`) nach und wartet
   endlos auf eine Antwort; `< /dev/null` lässt eine unerwartete Rückfrage
   sofort mit Fehler abbrechen statt zu hängen. In meinem Emacs tangelt `org-auto-tangle` beim Speichern
   (`#+auto_tangle: t`); deine Änderungen speichert Emacs nicht, also trotzdem
   per Batch tangeln. Neue Emacs-Lisp-Blöcke landen über die Vorgabe im Kopf
   (`header-args:emacs-lisp :tangle init.el`) in `init.el`; der Einheitlichkeit
   halber trotzdem `:tangle "init.el"` dazuschreiben, nicht Tangelnde mit
   `:tangle no`. Tests nur mit Testdateien im Scratch-Ordner, nie
   gegen `~/emacs/org/Agenda.org` o. Ä. Ein Batch-Emacs mit `init.el` schreibt
   sonst z. B. `~/emacs/bookmarks` (Lesezeichen „org-capture-last-stored“); danach
   `git status` in `~/emacs` prüfen und eigene Nebenwirkungen zurücknehmen.
6. Commit mit kurzer, aussagekräftiger deutscher Nachricht. Für das Handbuch einen
   eigenen Commit im Repo `~/emacs`. **Pushen nur auf Nachfrage.** Änderungen, die
   ich selbst in `~/emacs` gemacht habe (z. B. `Agenda.org`, `bookmarks`), nicht
   mitcommitten.

## Org-Tabellen ausrichten

Ich nutze `org-hide-emphasis-markers` und `org-pretty-entities`. Mein Emacs richtet
Tabellen nach der sichtbaren Breite aus (ohne `=…=`). Für Roam-Notizen wie das Handbuch
im Batch so ausrichten:

```elisp
(setq org-hide-emphasis-markers t org-pretty-entities t)
;; Datei öffnen, (org-mode), (font-lock-ensure), dann jede Tabelle mit
;; (font-lock-ensure) und (org-table-align) ausrichten
```

In `EMAIL.org` und `emacs_config.org` sind Tabellen teils anders ausgerichtet: dort neue
Zeilen passend zu den vorhandenen einfügen, statt die ganze Datei neu auszurichten.

## Sonstiges

- Rechnernamen, NAS und wo in `~/emacs` committet wird, stehen in
  `AGENTS.local.md` (nicht im Repo, das Repo ist öffentlich). Vor Aussagen über
  „den anderen Rechner“ mit `hostname` prüfen, wo die Sitzung läuft.
- Private Werte (Mail-Adresse, Server, Konten) nie ins Repo schreiben, sondern
  nach `~/.config/emacs/privat.el` (Vorlage `privat.el.example` im Repo,
  Abschnitt „Private Werte“ in `emacs_config.org`).
- Bevor du größere Umbauten machst, erst einen Plan vorlegen.
