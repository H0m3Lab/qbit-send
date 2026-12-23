# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.3] - 2026-12-22

### Fixed
- A torrent saved while another one was being sent stayed in the folder until the next download. qbit-send looks again
  before it stops.
- With a password set, a server that is off was reported as a wrong login. It says "unreachable" now.
- A file that was sent but could not be moved away is reported (exit code 1) instead of counting as done.
- A category that starts with `@` or holds `;` was not sent as written.

### Docs
- The example settings put the password in single quotes: in double quotes a `$` in it was changed without a word. Check
  yours if your password has a `$`.

## [0.2.2] - 2026-12-22

### Fixed
- A server error, a redirect or a proxy's sign-in page no longer counts as a bad torrent: the file stays in the watch folder and
  goes with the next run. Before, a proxy answering 502 moved good torrents to `failed-torrents`.
- A torrent that makes qBittorrent itself fail (HTTP 500) stays too, and the files after it are still sent.
- Naming a file that does not exist is reported as an error.
- The folder watcher also works when the script's own path contains a `%`.

### Docs
- Plain-English code comments, section by section (no code changes).

## [0.2.1] - 2026-12-09

### Security
- A link in the watch folder (e.g. `x.torrent -> ~/.ssh/id_ed25519` from an unpacked archive) was followed and the
  file it points to uploaded. Links are now skipped.
- A `user:password@` part in `QBIT_URL` ended up in the log and on curl's command line; such a URL is now refused
  (use `QBIT_USER`/`QBIT_PASS`).
- Control characters in server replies and file names (terminal escape codes, fake log lines) are removed before
  printing or logging.
- The Nautilus script treated selected file names as patterns (`*.torrent` could expand to other files).

### Fixed
- A second file with the same name replaced the first in `sent-torrents`/`failed-torrents`; it is now kept as
  `name (2).torrent` (never delete a .torrent). (Claude weekly audit 2026-12-09.)

## [0.2.0] - 2026-12-09

### Breaking
- With a password set, a plain `http://` `QBIT_URL` to another machine is now **refused** (nothing is sent; the
  files stay where they are). Upgrade: use an `https://` address (qBittorrent's HTTPS option or a reverse proxy
  with a certificate), or set `QBIT_ALLOW_HTTP=1` to keep sending over http with a warning.
  `QBIT_REQUIRE_HTTPS` is no longer needed and is ignored.

### Security
- Passwords and session cookies no longer cross the network unencrypted by default (Claude weekly audit
  2026-12-09).

## [0.1.3] - 2026-12-09

### Security
- The loopback exemption of the plain-http check matched any host name starting with `127.` (`127.example.com`),
  so `QBIT_REQUIRE_HTTPS=1` let a password go to such a host over http. Only real `127.x.y.z` addresses,
  `localhost` and `::1` count as loopback now.

## [0.1.2] - 2026-12-09

### Security
- **Password over plain http (medium):** the example settings used an `http://` address, and the login sends the
  Web UI password and then the session cookie to it, readable by anyone on the network path. The example and README
  now use `https://`. When a password is set and `QBIT_URL` is plain http to another machine (not localhost /
  127.x / ::1), qbit-send prints and logs a warning; existing http setups keep working. New setting
  `QBIT_REQUIRE_HTTPS=1` refuses instead (nothing sent, files stay). Found by a Codex read-only audit; tests added
  first and failed before the fix.

### Fixed
- **Login with qBittorrent 5.2 and later never worked:** since 5.2 a good login is answered with HTTP 204 and no body
  (a bad one with 401) instead of `Ok.`, so qbit-send reported "login FAILED" and sent nothing whenever `QBIT_USER`
  was set. Both answers are now understood. Adding torrents was not affected (5.2+ answers JSON, which was
  already handled).

## [0.1.1] - 2026-11-25

### Fixed
- Files with a comma or semicolon in the name (common for tracker downloads) could not be read by
  curl; this was reported as "qBittorrent unreachable" and stopped the whole batch.
- Torrents stayed stopped when qBittorrent is set to add new torrents stopped; they now start.
- The folder watcher and a manual or right-click send could run at once and send the same files
  twice; runs now take turns (`flock`).

### Changed
- Wait up to 120 seconds for qBittorrent's answer instead of 30 (`QBIT_TIMEOUT`). A timeout leaves
  the file in place; a retry of a torrent that did arrive counts as sent ("already in qBittorrent").
- A torrent qBittorrent already has (409 Conflict) moves to `sent-torrents/`, not `failed-torrents/`.

### Added
- `QBIT_CATEGORY` setting: add torrents under a qBittorrent category.

## [0.1.0] - 2026-11-24

### Added
- First public release: send `.torrent` files to qBittorrent's Web API, by name or every file in the
  download folder; sent files move to `sent-torrents/`, rejected ones to `failed-torrents/`.
- `--install`: systemd user path unit that sends new downloads automatically, plus "Send to
  qBittorrent" right-click actions for KDE Dolphin and GNOME Files. `--uninstall` undoes it.
- Optional Web UI login (password over stdin, never on a command line); works without one when
  qBittorrent whitelists the network.
- Files stay in place when qBittorrent is unreachable or refuses the login.
- Settings file `~/.config/qbit-send.conf`, log `~/.local/state/qbit-send.log`, desktop pop-ups.

[Unreleased]: https://github.com/H0m3Lab/qbit-send/compare/v0.2.3...HEAD
[0.2.3]: https://github.com/H0m3Lab/qbit-send/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/H0m3Lab/qbit-send/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/H0m3Lab/qbit-send/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/H0m3Lab/qbit-send/compare/v0.1.3...v0.2.0
[0.1.3]: https://github.com/H0m3Lab/qbit-send/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/H0m3Lab/qbit-send/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/H0m3Lab/qbit-send/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/H0m3Lab/qbit-send/releases/tag/v0.1.0
