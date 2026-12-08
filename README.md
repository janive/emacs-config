# Emacs-Konfiguration

Meine Konfiguration für **GNU Emacs 31** unter **Debian 13 (Trixie)** und LMDE,
als literate config in Org.

- [`emacs_config.org`](emacs_config.org) ist die
  eigentliche Konfiguration. `init.el` wird daraus getangelt und ist nicht im
  Repo.
- Schwerpunkte: Org (Agenda, Capture, Org-Roam, Blog mit ox-hugo), Mail mit
  mu4e/mbsync/msmtp, Elfeed, Mastodon und Programmierung mit Tree-Sitter.
- [`emacs-setup.sh`](emacs-setup.sh) richtet einen Rechner ein: Pakete,
  Emacs-Build ([`build-emacs.sh`](build-emacs.sh), siehe
  [`EMACS-BUILD.org`](EMACS-BUILD.org)), Tangeln und Links.
- Mail-Einrichtung: [`EMAIL.org`](EMAIL.org) und
  [`email-setup.sh`](email-setup.sh).

Persönliche Werte (Mail-Adresse, Server, Konten) stehen nicht im Repo, sondern
in `~/.config/emacs/privat.el`. Die Vorlage ist
[`privat.el.example`](privat.el.example).

## Hinweis

**Persönliche Konfiguration – keine Beiträge, Issues oder Pull Requests.
Nutzung auf eigene Gefahr.**
