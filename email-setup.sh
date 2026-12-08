#!/usr/bin/env bash
# Richtet E-Mail (mailbox.org, mu4e) und Kontakte (CardDAV) auf diesem
# Rechner ein. Idempotent: beliebig oft ausführbar, erledigte Schritte
# werden übersprungen. Vorhandene Konfigurationsdateien mit anderem Inhalt
# werden NICHT überschrieben, sondern nach <name>.bak-<datum> verschoben.
#
#   ./email-setup.sh        einrichten
#   ./email-setup.sh -n     Probelauf: nur anzeigen, was passieren würde
#
# Voraussetzungen:
#   - angemeldet in der grafischen Sitzung (GNOME-Schlüsselbund entsperrt)
#   - Emacs mit mu4e ist beendet (mu server sperrt die Datenbank)
#   - bei mailbox.org zwei Anwendungspasswörter: Mail (IMAP/SMTP) und
#     CalDAV/CardDAV. Das Skript fragt danach, falls sie noch nicht im
#     Schlüsselbund liegen.
#
# Die Konfiguration selbst steht in emacs_config.org
# (Abschnitt Email). Das Skript tangelt sie und führt die Schritte aus.
set -euo pipefail

repo="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
org="$repo/emacs_config.org"
stamp="$(date +%Y%m%d-%H%M%S)"

# Eigene Adresse aus ~/.config/emacs/privat.el (nicht im Repo)
privat="${EMACS_PRIVAT:-$HOME/.config/emacs/privat.el}"
if [[ ! -r $privat ]]; then
    echo "Fehlt: $privat (Vorlage: $repo/privat.el.example)" >&2
    exit 1
fi
adresse="$(emacs -Q --batch --eval "(progn (load \"$privat\" nil t) (princ my/mail-adresse))")"
[[ $adresse == *@* ]] || { echo "my/mail-adresse fehlt in $privat" >&2; exit 1; }
pakete=(isync mu4e msmtp vdirsyncer khard libsecret-tools)
maildir="$HOME/Mail"
kontakte="$HOME/.local/share/contacts"

dry=0
for a in "$@"; do
    case "$a" in
        -n|--dry-run) dry=1 ;;
        -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $a" >&2; exit 2 ;;
    esac
done

run() { if (( dry )); then echo "  [probe] $*"; else "$@"; fi; }
schritt() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
info() { echo "  $*"; }
fehler() { echo "FEHLER: $*" >&2; exit 1; }

# --- Vorprüfungen ------------------------------------------------------------
schritt "Vorprüfungen"
[[ $EUID -ne 0 ]] || fehler "Bitte als normaler Benutzer starten (nicht mit sudo)."
[[ -f "$org" ]] || fehler "$org nicht gefunden."
if pgrep -u "$(id -u)" -f '^(/usr/bin/)?mu server' >/dev/null; then
    if (( dry )); then
        info "WARNUNG: mu4e läuft (mu server). Für die echte Einrichtung Emacs beenden."
    else
        fehler "mu4e läuft (mu server). Bitte Emacs beenden und erneut starten."
    fi
fi
if ! busctl --user status org.freedesktop.secrets >/dev/null 2>&1; then
    fehler "Kein Schlüsselbund erreichbar (org.freedesktop.secrets). In der grafischen Sitzung starten."
fi
info "ok"

# --- 1. Pakete ---------------------------------------------------------------
schritt "1. Pakete"
fehlend=()
for p in "${pakete[@]}"; do
    dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || fehlend+=("$p")
done
if (( ${#fehlend[@]} )); then
    info "Installiere: ${fehlend[*]}"
    info "(Fragt msmtp nach AppArmor: \"Nein\" wählen.)"
    run sudo apt install "${fehlend[@]}"
else
    info "alle vorhanden"
fi

# --- 2. Passwörter im Schlüsselbund ---------------------------------------
schritt "2. Passwörter im Schlüsselbund"
passwort() {  # passwort <service> <label> <wofür>
    if secret-tool lookup service "$1" user "$adresse" >/dev/null 2>&1; then
        info "$2: vorhanden"
    else
        info "$2 fehlt. Bei mailbox.org unter Einstellungen → Sicherheit →"
        info "Anwendungspasswörter ein Passwort für $3 anlegen und hier eingeben:"
        run secret-tool store --label="$2" service "$1" user "$adresse"
    fi
}
passwort mailbox-mail "mailbox.org Mail" "Mail (IMAP/SMTP)"
passwort mailbox-dav "mailbox.org CardDAV" "CalDAV/CardDAV"

# --- 3. Konfiguration aus der Org-Datei tangeln -----------------------------
schritt "3. Konfiguration tangeln"
# Eine Kopie der Org-Datei in ein leeres Test-HOME tangeln ("~/..." landet
# dort, init.el neben der Kopie). Dann jede Datei vergleichen und nur
# Abweichendes übernehmen. So ändert auch der Probelauf nichts.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/org"
cp "$org" "$tmp/org/"
EMACS_PRIVAT="$privat" HOME="$tmp/home" emacs --batch -Q \
    --eval '(require (quote ob-tangle))' \
    --eval '(setq org-confirm-babel-evaluate nil)' \
    --eval "(org-babel-tangle-file \"$tmp/org/$(basename "$org")\")" 2>&1 \
    | grep -E "Tangled|rror" | sed 's/^/  /' || true

# init.el: Zeile 2 ist der Zeitstempel, beim Vergleich nicht beachten
init_neu="$tmp/org/init.el"; init_ziel="$repo/init.el"
if [[ -f "$init_ziel" ]] && cmp -s <(sed 2d "$init_neu") <(sed 2d "$init_ziel"); then
    info "unverändert: init.el"
else
    sed -i "2s/.*/;; We last tangled this on $(date '+%F %T %z')./" "$init_neu"
    info "geschrieben: init.el"
    run cp "$init_neu" "$init_ziel"
fi

# Nur Dateien aus "~/"-Blöcken übernehmen (keine Emacs-Reste aus dem Test-HOME)
mapfile -t ziele < <(grep -oE ':tangle "~/[^"]+"' "$org" | sed -E 's/:tangle "~\/(.*)"/\1/' | sort -u)
for rel in "${ziele[@]}"; do
    neu="$tmp/home/$rel"; ziel="$HOME/$rel"
    [[ -f "$neu" ]] || { info "nicht erzeugt: ~/$rel"; continue; }
    if [[ -f "$ziel" ]] && cmp -s "$neu" "$ziel"; then
        info "unverändert: ~/$rel"
        continue
    fi
    if [[ -e "$ziel" ]]; then
        info "gesichert:   ~/$rel → ~/$rel.bak-$stamp"
        run mv "$ziel" "$ziel.bak-$stamp"
    fi
    info "geschrieben: ~/$rel"
    run mkdir -p "$(dirname "$ziel")"
    run cp -p "$neu" "$ziel"
done

# --- 4. Mails: erster Abgleich und Index ------------------------------------
schritt "4. Mails abgleichen und indizieren"
run mkdir -p "$maildir/mailbox"
if [[ ! -d "$maildir/mailbox/INBOX" ]]; then
    info "Erster Abgleich, das dauert je nach Postfach länger (ca. 2 GB) …"
fi
run mbsync -a
if [[ -d "$HOME/.cache/mu/xapian" ]]; then
    info "mu-Datenbank vorhanden"
else
    run mu init --maildir="$maildir" --my-address="$adresse"
fi
run mu index --quiet
(( dry )) || info "$(mu find '' 2>/dev/null | wc -l) Mails im Index"

# --- 5. Kontakte -------------------------------------------------------------
schritt "5. Kontakte abgleichen"
# discover fragt für jedes neue Adressbuch nach, ob es lokal angelegt werden soll
if (( dry )); then
    echo "  [probe] vdirsyncer discover (alle Fragen mit y)"
else
    vdirsyncer discover < <(yes y) | sed 's/^/  /'
fi
run vdirsyncer sync
if [[ -d "$kontakte/32" ]]; then
    (( dry )) || info "$(ls "$kontakte/32" | wc -l) Einträge im Adressbuch \"Kontakte\""
else
    info "WARNUNG: $kontakte/32 fehlt – Pfad in khard.conf (Org-Datei) prüfen."
fi

# --- 6. Timer ----------------------------------------------------------------
schritt "6. Timer einschalten"
run systemctl --user daemon-reload
run systemctl --user enable --now mail-abgleich.timer vdirsyncer.timer
(( dry )) || systemctl --user list-timers mail-abgleich.timer vdirsyncer.timer --no-pager | sed 's/^/  /'

# --- 7. Emacs-Paket khardel --------------------------------------------------
schritt "7. Emacs-Pakete"
# Würde Emacs beim Start auch selbst installieren (use-package :ensure t),
# so muss der erste Start nicht darauf warten.
if (( dry )); then
    echo "  [probe] khardel von MELPA installieren (falls fehlend)"
else
    emacs --batch --eval '(progn
      (require (quote package))
      (add-to-list (quote package-archives) (quote ("melpa" . "https://melpa.org/packages/")) t)
      (package-initialize)
      (if (package-installed-p (quote khardel))
          (message "  khardel: vorhanden")
        (package-refresh-contents)
        (package-install (quote khardel))
        (message "  khardel: installiert")))' 2>&1 | grep -E "khardel:|rror"
fi

# --- Fertig ------------------------------------------------------------------
schritt "Fertig"
if [[ "$(readlink -f "$HOME/.config/emacs/init.el" 2>/dev/null)" != "$repo/init.el" ]]; then
    info "HINWEIS: ~/.config/emacs/init.el zeigt nicht auf dieses Repo."
    info "         Emacs nutzt dann die neue Konfiguration nicht."
fi
info "Emacs starten, mu4e mit C-c m m öffnen. Testmail an $adresse schicken."
