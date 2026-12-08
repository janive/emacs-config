#!/usr/bin/env bash
# GNU Emacs aus dem Quell-Tarball bauen und nach ~/.local installieren
# (Debian 13 „Trixie“ bzw. LMDE, Wayland oder X11). Unabhängig von apt, kein .deb.
# Anleitung, Update und Deinstallation: EMACS-BUILD.org im selben Ordner.
#
#   ./build-emacs.sh [Optionen] [VERSION]      VERSION ohne Angabe: Datei EMACS_VERSION
#
# Optionen:
#   --no-deps     Build-Abhängigkeiten nicht per apt installieren
#   --clean       vorhandenen Quellordner ~/src/emacs-VERSION neu entpacken
#   --lto         zusätzlich Link-Time-Optimization (Build deutlich länger)
#   --toolkit=T   pgtk (Wayland) oder gtk3 (X11); ohne Angabe nach
#                 XDG_SESSION_TYPE der laufenden Sitzung
#   -h, --help    diese Hilfe
#
# Umgebungsvariablen (optional):
#   EMACS_PREFIX      Installationsziel           (Vorgabe: ~/.local)
#   EMACS_SRC         Ordner für Tarballs/Quellen (Vorgabe: ~/src)
#   EMACS_JOBS        parallele Jobs für make     (Vorgabe: nproc)
#   EMACS_CFLAGS      Compiler-Flags              (Vorgabe: -O2 -g3 -march=native)
#   EMACS_TOOLKIT     pgtk oder gtk3, wie --toolkit
#   EMACS_SIGNER_FPR  zusätzlicher erlaubter Signatur-Fingerabdruck (40 Hex),
#                     nur nach eigener Prüfung setzen (siehe EMACS-BUILD.org)
#
# sudo braucht das Script nur für apt: Build-Abhängigkeiten installieren und
# die Laufzeitbibliotheken des Builds als „manuell installiert“ markieren.

# Deutsche Anführungszeichen „…“ in Meldungen sind Absicht:
# shellcheck disable=SC1111
set -euo pipefail

# ---------------------------------------------------------------------------
# Einstellungen
# ---------------------------------------------------------------------------
# Vorgabe-Version steht in EMACS_VERSION neben dem Script (auch für emacs-setup.sh)
version="$(cat "$(dirname "$(readlink -f "$0")")/EMACS_VERSION" 2>/dev/null || echo 31.1)"
deps=1
clean=0
lto=0
toolkit="${EMACS_TOOLKIT:-}"

prefix="${EMACS_PREFIX:-$HOME/.local}"
srcroot="${EMACS_SRC:-$HOME/src}"
jobs="${EMACS_JOBS:-$(nproc)}"
# -O2 ist die Vorgabe von Emacs. -march=native nutzt alle Befehle dieser CPU
# (bringt wenig, kostet nichts, weil jeder Rechner selbst baut). -g3 behält
# die Debug-Infos für brauchbare Backtraces, die Laufzeit ändert das nicht.
cflags="${EMACS_CFLAGS:--O2 -g3 -march=native}"

mirror="https://ftp.gnu.org/gnu"

# Fingerabdrücke der Emacs-Release-Manager, die bisher Tarballs signiert
# haben (aus dem GNU-Keyring, 2026-12-06 geprüft). Ein neuer Signierer führt
# zum Abbruch: dann von Hand prüfen und EMACS_SIGNER_FPR setzen.
signers=(
    17E90D521672C04631B1183EE78DAE0F3115E06B   # Eli Zaretskii (30.2)
    9B917007AE030E36E4FC248B695B7AE4BF066240   # Sean Whitton (31.1)
    BB02E407AE9EAA87C9E72A1D2D4E1FE95957135D   # Stefan Kangas (30.1)
)
[[ -n ${EMACS_SIGNER_FPR:-} ]] && signers+=("${EMACS_SIGNER_FPR^^}")

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------
schritt() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info()    { printf '    %s\n' "$*"; }
warnung() { printf '\033[1;33mWarnung:\033[0m %s\n' "$*" >&2; }
fehler()  { printf '\033[1;31mFehler:\033[0m %s\n' "$*" >&2; exit 1; }
trap 'fehler "abgebrochen in Zeile $LINENO (Befehl: $BASH_COMMAND)"' ERR

hilfe() { sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p}' "$0"; }

while (($#)); do
    case $1 in
        --no-deps) deps=0 ;;
        --clean)   clean=1 ;;
        --lto)     lto=1 ;;
        --toolkit=*) toolkit=${1#--toolkit=} ;;
        -h|--help) hilfe; exit 0 ;;
        -*)        fehler "unbekannte Option: $1 (siehe --help)" ;;
        *)         version=$1 ;;
    esac
    shift
done

[[ $version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] \
    || fehler "Version „$version“ sieht nicht wie 31.1 aus"
((EUID != 0)) || fehler "bitte als normaler Benutzer starten, nicht mit sudo"

name="emacs-$version"
tarball="$srcroot/$name.tar.xz"
builddir="$srcroot/$name"
bindir="$prefix/bin"
appdir="$prefix/share/applications"

for cmd in curl gpg tar xz make sed; do
    command -v "$cmd" >/dev/null || fehler "„$cmd“ fehlt"
done

# pgtk ist für Wayland gedacht, unter X11 rät Emacs davon ab (Darstellung,
# Eingabe). Dort das klassische GTK3-Toolkit mit X11 nehmen.
if [[ -z $toolkit ]]; then
    case ${XDG_SESSION_TYPE:-} in
        wayland) toolkit=pgtk ;;
        x11)     toolkit=gtk3 ;;
        *)       fehler "Sitzungsart unbekannt (XDG_SESSION_TYPE=„${XDG_SESSION_TYPE:-}“, z. B. per SSH).
    Bitte --toolkit=pgtk (Wayland) oder --toolkit=gtk3 (X11) angeben." ;;
    esac
fi
[[ $toolkit == pgtk || $toolkit == gtk3 ]] \
    || fehler "--toolkit muss pgtk oder gtk3 sein, nicht „$toolkit“"

schritt "Emacs $version → $prefix (Quellen in $builddir, $jobs Jobs, $toolkit)"

# ---------------------------------------------------------------------------
# 1. Build-Abhängigkeiten (einziger Schritt mit sudo, nur apt)
# ---------------------------------------------------------------------------
gccver="$(gcc -dumpversion 2>/dev/null | cut -d. -f1 || true)"
if ((deps)); then
    schritt "Build-Abhängigkeiten installieren (apt, braucht sudo)"
    grep -rqsE '^(deb-src |Types:.*deb-src)' /etc/apt/sources.list /etc/apt/sources.list.d/ \
        || fehler "keine deb-src-Quelle aktiv – apt build-dep geht so nicht"
    # libgccjit-dev heißt in Debian nach der gcc-Version (Trixie: 14). Es muss
    # zur gcc-Version passen, sonst scheitert die native Kompilierung.
    [[ -n $gccver ]] || gccver=14
    extra=("libgccjit-$gccver-dev" libtree-sitter-dev libsqlite3-dev)
    info "apt-get build-dep emacs + ${extra[*]}"
    sudo apt-get update
    # Stammen Bibliotheken aus Backports (z. B. libwayland-client0 mit Mesa
    # aus Backports), verlangt das -dev-Paket aus Trixie die ältere Version
    # und build-dep scheitert. Solche -dev-Pakete vorher aus Backports holen.
    # LMDE hat eigene Codenamen, nennt die Debian-Basis in DEBIAN_CODENAME.
    # shellcheck disable=SC1091
    codename="$(. /etc/os-release; echo "${DEBIAN_CODENAME:-${VERSION_CODENAME:-}}")"
    mapfile -t bpo < <(LC_ALL=C apt-get -s build-dep emacs 2>&1 | awk '
        /^ [^ ]+ : / { pkg = $1 }
        / but [^ ]*~bpo[^ ]* is to be installed/ && pkg { print pkg }' | sort -u)
    if ((${#bpo[@]})) && [[ -n $codename ]]; then
        info "aus $codename-backports (passend zu installierten Bibliotheken): ${bpo[*]}"
        sudo apt-get install -y -t "$codename-backports" "${bpo[@]}"
    fi
    sudo apt-get build-dep -y emacs
    sudo apt-get install -y --no-install-recommends "${extra[@]}" curl gnupg xz-utils
else
    schritt "Build-Abhängigkeiten übersprungen (--no-deps)"
fi

# ---------------------------------------------------------------------------
# 2. Tarball und Signatur laden, Signatur prüfen
# ---------------------------------------------------------------------------
mkdir -p "$srcroot"
schritt "Tarball und Signatur laden"
for f in "$tarball" "$tarball.sig"; do
    if [[ -s $f ]]; then
        info "vorhanden: $f"
    else
        info "lade $(basename "$f")"
        curl -fL --proto '=https' --tlsv1.2 --retry 3 -o "$f.part" \
            "$mirror/emacs/$(basename "$f")" \
            || { rm -f "$f.part"; fehler "Download fehlgeschlagen – gibt es Version $version?"; }
        mv "$f.part" "$f"
    fi
done

schritt "GPG-Signatur prüfen"
# Eigener, temporärer GPG-Ordner: der persönliche Schlüsselbund bleibt
# unberührt. Den GNU-Keyring einmal laden und für spätere Builds behalten.
keyring="$srcroot/gnu-keyring.gpg"
if [[ ! -s $keyring ]]; then
    info "lade GNU-Keyring"
    curl -fL --proto '=https' --tlsv1.2 -o "$keyring.part" "$mirror/gnu-keyring.gpg"
    mv "$keyring.part" "$keyring"
fi
gnupghome="$(mktemp -d)"
trap 'rm -rf "$gnupghome"' EXIT
gpg --homedir "$gnupghome" --quiet --batch --import "$keyring" 2>/dev/null || true

status="$(gpg --homedir "$gnupghome" --batch --status-fd 1 \
          --verify "$tarball.sig" "$tarball" 2>/dev/null || true)"
fpr="$(awk '$2=="VALIDSIG"{print $3}' <<<"$status")"
if [[ -z $fpr ]]; then
    rm -f "$tarball" "$tarball.sig"
    fehler "Signatur ungültig oder Schlüssel unbekannt – Tarball gelöscht, Abbruch"
fi
grep -q ' EXPKEYSIG ' <<<"$status" \
    && warnung "Signaturschlüssel ist im Keyring abgelaufen (Signatur selbst gültig)"
erlaubt=0
for s in "${signers[@]}"; do [[ $fpr == "$s" ]] && erlaubt=1; done
if ((!erlaubt)); then
    uid="$(gpg --homedir "$gnupghome" --list-keys "$fpr" 2>/dev/null | awk '/^uid/{$1="";print;exit}')"
    fehler "gültige Signatur, aber unbekannter Signierer:
    $fpr ($uid)
    Fingerabdruck mit der Release-Ankündigung auf info-gnu/emacs-devel
    vergleichen und bei Übereinstimmung erneut starten mit
    EMACS_SIGNER_FPR=$fpr $0 $version"
fi
info "gültig, signiert von $fpr"

# ---------------------------------------------------------------------------
# 3. Entpacken
# ---------------------------------------------------------------------------
if ((clean)) && [[ -d $builddir ]]; then
    schritt "Alten Quellordner entfernen (--clean)"
    rm -rf -- "$builddir"
fi
if [[ -d $builddir ]]; then
    schritt "Quellordner vorhanden, wird weiterverwendet ($builddir)"
else
    schritt "Entpacken"
    tar -xJf "$tarball" -C "$srcroot"
fi

# ---------------------------------------------------------------------------
# 4. configure
# ---------------------------------------------------------------------------
# Toolkit (siehe oben):
#   pgtk: --with-pgtk          natives Wayland (Sway), kein X11
#   gtk3: --with-x-toolkit=gtk3 --with-xinput2
#                              X11 (Cinnamon); XInput2 für pixel-scroll-precision-mode
# --with-native-compilation=aot  alle mitgelieferten Lisp-Dateien schon beim
#                              Build nativ kompilieren (Build dauert länger,
#                              Emacs startet danach ohne JIT-Nacharbeit)
# --with-tree-sitter           *-ts-mode (Bash, Python, JSON, …)
# --with-modules               dynamische Module (z. B. vterm, jinx) möglich
# --with-sqlite3               org-roam nutzt das eingebaute SQLite; explizit,
#                              damit configure abbricht, statt es wegzulassen
confopts=(
    --prefix="$prefix"
    --with-native-compilation=aot
    --with-tree-sitter
    --with-modules
    --with-sqlite3
)
if [[ $toolkit == pgtk ]]; then
    confopts+=(--with-pgtk)
    pruefen=(HAVE_PGTK)
else
    confopts+=(--with-x-toolkit=gtk3 --with-xinput2)
    pruefen=(HAVE_X_WINDOWS USE_GTK HAVE_GTK3 HAVE_XINPUT2)
fi
((lto)) && confopts+=(--enable-link-time-optimization)
pruefen+=(HAVE_NATIVE_COMP HAVE_TREE_SITTER HAVE_MODULES HAVE_SQLITE3)

schritt "configure"
info "CFLAGS=$cflags"
info "${confopts[*]}"
cd "$builddir"
./configure "${confopts[@]}" CFLAGS="$cflags" >configure.out 2>&1 \
    || { tail -30 configure.out; fehler "configure fehlgeschlagen, siehe $builddir/configure.out"; }

# Prüfen, ob alles Gewünschte wirklich eingebaut wird
fehlt=()
for def in "${pruefen[@]}"; do
    grep -q "^#define $def 1" src/config.h || fehlt+=("$def")
done
((${#fehlt[@]} == 0)) || fehler "configure hat abgeschaltet: ${fehlt[*]} (siehe configure.out)"
info "alle aktiv: ${pruefen[*]}"

# ---------------------------------------------------------------------------
# 5. Bauen und installieren
# ---------------------------------------------------------------------------
schritt "make -j$jobs (dauert mit aot eine Weile)"
make -j"$jobs"

schritt "make install"
make install

# ---------------------------------------------------------------------------
# 6. Desktop-Dateien auf absolute Pfade umstellen
# ---------------------------------------------------------------------------
# Debian liefert gleichnamige Dateien in /usr/share/applications. Die in
# ~/.local/share/applications haben Vorrang; mit absolutem Pfad startet
# Fuzzel/Wofi garantiert diesen Build, egal wie PATH aussieht.
schritt "Desktop-Dateien anpassen"
for d in emacs.desktop emacsclient.desktop; do
    [[ -f $appdir/$d ]] || fehler "$appdir/$d fehlt nach make install"
done
# Nur die vier Dateien von Emacs selbst, nicht eigene wie emacs-open.desktop
for f in "$appdir"/{emacs,emacsclient,emacs-mail,emacsclient-mail}.desktop; do
    [[ -f $f ]] || continue
    # Nur Exec/TryExec-Zeilen; „emacs“/„emacsclient“ als eigenes Wort (am
    # Zeilenanfang nach =, nach Leerzeichen oder Anführungszeichen).
    sed -i -E "/^(Try)?Exec=/{
        s#(=|[[:space:]]|\")(emacsclient|emacs)([[:space:]]|\"|\$)#\1$bindir/\2\3#g
        s#(=|[[:space:]]|\")(emacsclient|emacs)([[:space:]]|\"|\$)#\1$bindir/\2\3#g
    }" "$f"
    info "$(basename "$f"):"
    grep -E '^(Try)?Exec=' "$f" | sed 's/^/      /'
done
grep -q "^Exec=$bindir/emacs " "$appdir/emacs.desktop" \
    || fehler "Exec-Zeile in emacs.desktop nicht wie erwartet"
grep -qE "^Exec=.*$bindir/emacsclient" "$appdir/emacsclient.desktop" \
    || fehler "Exec-Zeile in emacsclient.desktop nicht wie erwartet"

if command -v update-desktop-database >/dev/null; then
    update-desktop-database "$appdir"
fi
if command -v gtk-update-icon-cache >/dev/null && [[ -d $prefix/share/icons/hicolor ]]; then
    gtk-update-icon-cache -f -t "$prefix/share/icons/hicolor"
fi

# ---------------------------------------------------------------------------
# 7. Laufzeitbibliotheken vor apt autoremove schützen
# ---------------------------------------------------------------------------
# apt build-dep markiert alles als „automatisch installiert“. Werden später die
# Debian-Emacs-Pakete entfernt, würde apt autoremove z. B. libgccjit0 und
# libtree-sitter0.22 mitnehmen – dieser Build startet dann nicht mehr.
# Für die JIT-Kompilierung neuer Pakete braucht native-comp außerdem
# libgccjit-N-dev samt gcc/binutils.
if ((deps)); then
    schritt "Laufzeitbibliotheken als manuell installiert markieren (sudo)"
    # ldd meldet je nach usrmerge /lib/… oder /usr/lib/…, dpkg kennt nur
    # einen der beiden Pfade: beide probieren.
    mapfile -t libs < <(
        ldd "$bindir/emacs" | awk '/=> \//{print $3}' | while read -r lib; do
            dpkg -S "$lib" 2>/dev/null || dpkg -S "/usr${lib#/usr}" 2>/dev/null \
                || dpkg -S "${lib#/usr}" 2>/dev/null \
                || dpkg -S "$(readlink -f "$lib")" 2>/dev/null || true
        done | cut -d: -f1 | sort -u)
    libs+=("libgccjit-$gccver-dev")
    info "${#libs[@]} Pakete"
    sudo apt-mark manual "${libs[@]}" >/dev/null
fi

# ---------------------------------------------------------------------------
# 8. Ergebnis
# ---------------------------------------------------------------------------
schritt "Fertig"
"$bindir/emacs" --version | head -1
"$bindir/emacs" -Q --batch --eval '
(progn
  (princ (format "system-configuration-options:\n  %s\n" system-configuration-options))
  (princ (format "Toolkit: %s   native-comp: %s   tree-sitter: %s (ABI %s)   sqlite: %s\n"
                 (if (featurep (quote pgtk)) "pgtk" "gtk3/X11")
                 (native-comp-available-p)
                 (treesit-available-p)
                 (and (treesit-available-p) (treesit-library-abi-version))
                 (sqlite-available-p))))'

hash -r
if [[ $(command -v emacs) != "$bindir/emacs" ]]; then
    warnung "„emacs“ im PATH ist $(command -v emacs), nicht $bindir/emacs"
fi
cat <<EOF

Nächste Schritte (siehe EMACS-BUILD.org):
  - laufendes Emacs beenden und neu starten
  - Pakete neu kompilieren: emacs-setup.sh update (erkennt veraltete .elc)
    oder in Emacs einmal M-x package-recompile-all
  - *Warnings* und *Messages* durchsehen
Deinstallieren: make -C $builddir uninstall  (Quellordner deshalb behalten)
EOF
