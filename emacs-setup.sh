#!/usr/bin/env bash
# Meine Emacs-Umgebung auf einem Debian-Rechner einrichten oder aktualisieren:
# Debian-Pakete, Repos, Emacs-Build, Tangeln, Links, ELPA-Pakete, Schriften.
# Anleitung: EMACS-BUILD.org im selben Ordner.
#
#   ./emacs-setup.sh install [Optionen]   neuer Rechner
#   ./emacs-setup.sh update  [Optionen]   bestehender Rechner (git pull usw.)
#
# Optionen:
#   -n, --dry-run   nur anzeigen, was passieren würde
#   --claude        Claude Code installieren, falls es fehlt
#   --lsp           bash-language-server per npm nach ~/.local (holt nodejs, npm)
#   --mail          email-setup.sh ohne Rückfrage starten (nur bei install)
#   --no-build      Emacs nicht bauen, auch wenn die Version abweicht
#   -h, --help      diese Hilfe
#
# Neuer Rechner (SSH-Schlüssel für das NAS muss gehen):
#   git clone <nas-url>/emacs_config ~/git/emacs_config
#   ~/git/emacs_config/emacs-setup.sh install
#
# Die Emacs-Version steht in EMACS_VERSION, die Paketliste in
# debian-pakete.txt. sudo braucht das Script nur für apt.

# Deutsche Anführungszeichen „…“ in Meldungen sind Absicht:
# shellcheck disable=SC1111
set -euo pipefail

repo="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# Woher ~/emacs geklont wird (nur ohne Synology Drive): standardmäßig aus
# demselben Verzeichnis wie dieses Repo (Fetch-URL von origin).
git_basis="${EMACS_SETUP_GIT:-$(dirname "$(git -C "$repo" remote get-url origin 2>/dev/null || echo .)")}"
daten="$HOME/emacs"                     # Org-Daten (Agenda, Roam, Handbuch)
# ~/emacs wird per Synology Drive zwischen den Rechnern synchronisiert. Git
# dient dort nur der Versionierung und ist nur auf einem Rechner angeschlossen; es
# hält die Rechner nicht synchron. Mit Drive fasst das Script die
# Git-Verwaltung von ~/emacs deshalb nicht an (kein clone, pull, fetch).
# Ohne Drive (oder mit EMACS_DATEN_GIT=1) wird ~/emacs per Git geholt.
if [[ -d $HOME/.SynologyDrive && -z ${EMACS_DATEN_GIT:-} ]]; then
    daten_drive=1
else
    daten_drive=0
fi
confdir="$HOME/.config/emacs"
bindir="$HOME/.local/bin"
fontdir="$HOME/.local/share/fonts"
aporetic_version="1.2.0"
stamp="$(date +%Y%m%d-%H%M%S)"

modus=""
dry=0 claude=0 lsp=0 mail=0 build=1 nach_pull=0

schritt() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info()    { printf '    %s\n' "$*"; }
warnung() { printf '\033[1;33mWarnung:\033[0m %s\n' "$*" >&2; }
fehler()  { printf '\033[1;31mFehler:\033[0m %s\n' "$*" >&2; exit 1; }
trap 'fehler "abgebrochen in Zeile $LINENO (Befehl: $BASH_COMMAND)"' ERR
run()     { if ((dry)); then printf '    [probe] %s\n' "$*"; else "$@"; fi; }
hilfe()   { sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p}' "$0"; }

args=("$@")
while (($#)); do
    case $1 in
        install|update) modus=$1 ;;
        -n|--dry-run)   dry=1 ;;
        --claude)       claude=1 ;;
        --lsp)          lsp=1 ;;
        --mail)         mail=1 ;;
        --no-build)     build=0 ;;
        --nach-pull)    nach_pull=1 ;;   # intern: nach Selbst-Update neu gestartet
        -h|--help)      hilfe; exit 0 ;;
        *)              fehler "unbekannt: $1 (siehe --help)" ;;
    esac
    shift
done
[[ -n $modus ]] || { hilfe; exit 1; }
((EUID != 0)) || fehler "bitte als normaler Benutzer starten, nicht mit sudo"
[[ -r /etc/debian_version ]] || fehler "das Script ist für Debian gedacht"

want_version="$(tr -d '[:space:]' < "$repo/EMACS_VERSION")"
((dry)) && schritt "PROBELAUF – es wird nichts geändert"
schritt "emacs-setup $modus auf $(hostname) (Emacs $want_version)"

# ---------------------------------------------------------------------------
# Repos
# ---------------------------------------------------------------------------
# Das eigene Repo zuerst aktualisieren und das Script danach neu starten:
# git ersetzt die Datei (neue Inode), das laufende bash liest also gefahrlos
# die alte Fassung zu Ende, der Neustart nimmt die neue.
if [[ $modus == update ]] && ((!nach_pull)); then
    schritt "emacs_config aktualisieren (git pull)"
    vorher="$(git -C "$repo" rev-parse HEAD)"
    if ((dry)); then
        info "[probe] git -C $repo pull --ff-only"
    elif git -C "$repo" pull --ff-only; then
        if [[ $(git -C "$repo" rev-parse HEAD) != "$vorher" ]]; then
            info "neue Fassung geholt, starte das Script neu"
            exec "$repo/emacs-setup.sh" "${args[@]}" --nach-pull
        fi
    else
        warnung "git pull in $repo fehlgeschlagen – arbeite mit dem lokalen Stand weiter"
    fi
fi

schritt "Org-Daten ($daten)"
if ((daten_drive)); then
    if [[ -d $daten ]]; then
        info "per Synology Drive synchronisiert, Git wird hier nicht angefasst"
    else
        warnung "$daten fehlt. Erst Synology Drive einrichten und ~/emacs synchronisieren
    lassen, dann das Script erneut starten. Hier wird bewusst nicht geklont."
    fi
elif [[ -d $daten/.git ]]; then
    if [[ $modus == update ]]; then
        run git -C "$daten" pull --ff-only \
            || warnung "git pull in $daten fehlgeschlagen (eigene Änderungen?), bitte von Hand"
    else
        info "vorhanden"
    fi
elif [[ -e $daten ]]; then
    warnung "$daten existiert, ist aber kein Git-Repo – nicht angefasst"
else
    run git clone "$git_basis/emacs" "$daten"
fi

# ---------------------------------------------------------------------------
# Debian-Pakete
# ---------------------------------------------------------------------------
schritt "Debian-Pakete (debian-pakete.txt)"
mapfile -t pakete < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$repo/debian-pakete.txt")
((lsp)) && pakete+=(nodejs npm)
fehlend=()
for p in "${pakete[@]}"; do
    dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'ok installed' || fehlend+=("$p")
done
if ((${#fehlend[@]})); then
    info "fehlen: ${fehlend[*]}"
    run sudo apt-get update
    run sudo apt-get install -y "${fehlend[@]}"
else
    info "alle ${#pakete[@]} installiert"
fi

# ---------------------------------------------------------------------------
# Emacs bauen
# ---------------------------------------------------------------------------
schritt "Emacs"
have_version="$("$bindir/emacs" --batch --eval '(princ emacs-version)' 2>/dev/null || echo keine)"
info "installiert: $have_version, gewünscht: $want_version"
if [[ $have_version == "$want_version" ]]; then
    info "nichts zu tun"
elif ((!build)); then
    warnung "Version weicht ab, aber --no-build"
else
    run "$repo/build-emacs.sh" "$want_version"
fi

emacs="$bindir/emacs"
if [[ ! -x $emacs ]]; then
    emacs="$(command -v emacs || true)"
    [[ -n $emacs ]] || ((dry)) || fehler "kein Emacs gefunden"
    warnung "nutze $emacs statt eines eigenen Builds"
fi

# ---------------------------------------------------------------------------
# Tangeln und verlinken
# ---------------------------------------------------------------------------
# Tangeln schreibt init.el und die Mail-Dateien (~/.mbsyncrc, msmtp,
# vdirsyncer, khard, systemd-Units, ~/.local/bin/mail-abgleich).
schritt "Config tangeln"
# Private Werte (Mail-Adresse usw.) braucht das Tangeln. Quelle ist
# ~/emacs/org/privat.org (per Synology Drive auf allen Rechnern), sie wird
# jedes Mal nach ~/.config/emacs/privat.el getangelt. Fehlt sie und gibt es
# noch keine privat.el, Vorlage aus dem Repo kopieren – dann Werte eintragen.
if [[ -f $daten/org/privat.org ]]; then
    info "privat.el aus ${daten/#$HOME/\~}/org/privat.org"
    run "$emacs" -Q --batch --eval \
        "(progn (require 'org) (org-babel-tangle-file \"$daten/org/privat.org\"))" \
        2>&1 | grep -v '^Tangled' || true
elif [[ ! -e $confdir/privat.el ]]; then
    warnung "$confdir/privat.el fehlt – aus privat.el.example angelegt, bitte Werte eintragen"
    run mkdir -p "$confdir"
    run cp "$repo/privat.el.example" "$confdir/privat.el"
fi
(
    cd "$repo"
    run "$emacs" -Q --batch --eval \
        '(progn (require (quote org)) (setq org-confirm-babel-evaluate nil) (org-babel-tangle-file "emacs_config.org"))'
)
run systemctl --user daemon-reload || true

schritt "Links in $confdir"
run mkdir -p "$confdir"
for f in init.el emacs_config.org; do
    ziel="$repo/$f"
    link="$confdir/$f"
    if [[ -L $link && $(readlink -f "$link") == "$(readlink -f "$ziel")" ]]; then
        info "$f: ok"
        continue
    fi
    if [[ -e $link || -L $link ]]; then
        info "$f: vorhanden, wird nach $f.bak-$stamp verschoben"
        run mv "$link" "$link.bak-$stamp"
    fi
    run ln -s "$ziel" "$link"
    info "$f → $ziel"
done

# org-protocol:-Links (Webclips aus Firefox) an den laufenden Emacs. Nicht
# über emacsclient.desktop aus dem Emacs-Build: dessen Exec übergibt %F, also
# nur lokale Dateien. Die org-protocol-Adresse fiele weg, und es ginge nur ein
# leerer Frame auf. Deshalb ein eigener Eintrag mit %u.
schritt "Handler für org-protocol:"
appdir="$HOME/.local/share/applications"
handler="$appdir/emacs-org-protocol.desktop"
handler_text="[Desktop Entry]
Name=Emacs org-protocol
Comment=org-protocol:-Links (z. B. Webclips aus Firefox) an den laufenden Emacs
Exec=$bindir/emacsclient --no-wait %u
Icon=emacs
Type=Application
Terminal=false
NoDisplay=true
MimeType=x-scheme-handler/org-protocol;"
if [[ -f $handler && $(<"$handler") == "$handler_text" ]]; then
    info "emacs-org-protocol.desktop: ok"
elif ((dry)); then
    info "[probe] $handler schreiben"
else
    mkdir -p "$appdir"
    printf '%s\n' "$handler_text" >"$handler"
    info "emacs-org-protocol.desktop geschrieben"
fi
if command -v update-desktop-database >/dev/null; then
    run update-desktop-database "$appdir"
fi
run xdg-mime default emacs-org-protocol.desktop x-scheme-handler/org-protocol

# ---------------------------------------------------------------------------
# Schriften: Aporetic (nicht in Debian), feste Version von GitHub
# ---------------------------------------------------------------------------
schritt "Schrift Aporetic $aporetic_version"
neu=0
for familie in sans sans-mono serif serif-mono; do
    for stil in regularupright regularitalic boldupright bolditalic; do
        datei="aporetic-$familie-normal$stil.ttf"
        [[ -s $fontdir/$datei ]] && continue
        url="https://raw.githubusercontent.com/protesilaos/aporetic/$aporetic_version/aporetic-$familie/TTF/$datei"
        run mkdir -p "$fontdir"
        if ((dry)); then
            info "[probe] lade $datei"
        else
            if ! curl -fsSL --proto '=https' -o "$fontdir/$datei.part" "$url"; then
                rm -f "$fontdir/$datei.part"
                warnung "Download fehlgeschlagen: $datei"
                continue
            fi
            mv "$fontdir/$datei.part" "$fontdir/$datei"
        fi
        neu=$((neu + 1))
    done
done
if ((neu)); then
    info "$neu Dateien geladen"
    run fc-cache -f "$fontdir"
else
    info "vorhanden"
fi

# ---------------------------------------------------------------------------
# ELPA-Pakete, Tree-sitter, pdf-tools
# ---------------------------------------------------------------------------
schritt "ELPA-Pakete (installieren, ggf. neu kompilieren) und Tree-sitter"
if pgrep -u "$(id -u)" -f '(^|/)emacs(-[0-9.]+)?( |$)' >/dev/null; then
    info "(ein Emacs läuft – danach neu starten, damit es die Änderungen sieht)"
fi
# Kompiliert die Pakete auch neu, wenn ihre .elc von einer anderen
# Emacs-Version stammen (egal, wer Emacs gebaut hat).
# stdin von /dev/null: eine unerwartete Rückfrage bricht ab, statt zu hängen
if ((dry)); then
    info "[probe] $emacs --batch -l emacs-setup.el"
else
    "$emacs" --batch -l "$repo/emacs-setup.el" </dev/null \
        || warnung "beim Laden der Config gab es Fehler (siehe !!-Zeilen oben)"
fi

pdfdir=""
for d in "$confdir"/elpa/pdf-tools-*/; do [[ -d $d ]] && pdfdir=$d; done
if [[ -n $pdfdir && ! -x ${pdfdir}epdfinfo ]]; then
    schritt "pdf-tools: epdfinfo bauen"
    # -D: keine Pakete per apt (stehen in debian-pakete.txt)
    ( cd "${pdfdir}build/server" && run ./autobuild -D -i "$pdfdir" ) \
        || warnung "epdfinfo ließ sich nicht bauen, später M-x pdf-tools-install"
fi

# ---------------------------------------------------------------------------
# Optional: Claude Code, bash-language-server
# ---------------------------------------------------------------------------
if ((claude)); then
    schritt "Claude Code"
    if command -v claude >/dev/null; then
        info "vorhanden ($(command -v claude))"
    elif ((dry)); then
        info "[probe] curl -fsSL https://claude.ai/install.sh | bash"
    else
        curl -fsSL https://claude.ai/install.sh | bash
        info "danach einmal im Terminal „claude“ starten und anmelden"
    fi
fi

if ((lsp)); then
    schritt "bash-language-server (npm, nach ~/.local)"
    if command -v bash-language-server >/dev/null; then
        info "vorhanden"
    else
        run npm install -g --prefix "$HOME/.local" bash-language-server
    fi
fi

# ---------------------------------------------------------------------------
# Mail
# ---------------------------------------------------------------------------
if [[ $modus == install ]]; then
    schritt "Mail und Kontakte"
    if ((mail)); then
        run "$repo/email-setup.sh"
    elif [[ -t 0 ]] && ((!dry)); then
        read -r -p "    email-setup.sh jetzt starten (fragt Passwörter ab)? [j/N] " antwort
        if [[ $antwort == [jJyY]* ]]; then "$repo/email-setup.sh"; fi
    else
        info "später: $repo/email-setup.sh"
    fi
fi

# ---------------------------------------------------------------------------
schritt "Fertig"
if [[ -x $bindir/emacs ]]; then
    info "$("$bindir/emacs" --version | head -1) in $bindir"
fi
[[ $(command -v emacs || true) == "$bindir/emacs" ]] \
    || warnung "„emacs“ im PATH ist $(command -v emacs || echo nichts) – neu anmelden (~/.profile)?"
info "Emacs (neu) starten und *Warnings* ansehen."
