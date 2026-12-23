#!/bin/bash
# shellcheck disable=SC2034  # U, rc are read inside the eval'd check strings
# Tests for qbit-send. No qBittorrent and no systemd needed: curl and systemctl are stubbed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok   $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# stub curl: behaviour picked by $FAKE (sent | ok | conflict | invalid | down | forbidden | login-bad | login-204 |
# login-401 | slow)
mkdir -p "$T/bin"
cat > "$T/bin/curl" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
if [[ "$*" == *auth/login* ]]; then
  pw=$(cat); echo "login-pw=$pw" >> "$FAKE_LOG"
  [ "$FAKE" = login-down ] && exit 7
  # qBittorrent < 5.2: 200 "Ok." / 200 "Fails."; 5.2 and later: 204 with no body / 401
  case $FAKE in
    login-bad) body='Fails.' code=200 ;;
    login-204) body='' code=204 ;;
    login-401) body='Unauthorized' code=401 ;;
    *)         body='Ok.' code=200 ;;
  esac
  printf '%s' "$body"; [[ "$*" == *'%{http_code}'* ]] && printf '\n%s' "$code"
  exit 0
fi
# like real curl: the upload file must be readable via the quoted torrents=@"..." form field
for a in "$@"; do
  case $a in torrents=@*)
    f=${a#torrents=@}
    if [ "${f:0:1}" = '"' ]; then f=${f:1:${#f}-2}; f=${f//\\\"/\"}; f=${f//\\\\/\\}
    else f=${f%%[,;]*}; fi
    [ -r "$f" ] || { printf '\n000'; exit 26; } ;;
  esac
done
sleep "${FAKE_DELAY:-0}"
# another download lands in the folder while this one is being sent (once)
[ -n "${FAKE_DROP:-}" ] && [ ! -e "$FAKE_DROP.done" ] && touch "$FAKE_DROP" "$FAKE_DROP.done"
case $FAKE in
  slow)      printf '\n000'; exit 28 ;;
  sent|login-204) printf '{"success_count":1,"failure_count":0}\n200' ;;
  ok)        printf 'Ok.\n200' ;;
  conflict)  printf 'Conflict\n409' ;;
  invalid)   if [ -n "${FAKE_REPLY_ESC:-}" ]; then printf 'Error \033[2J\033]0;pwned\007 fake\n415'
             else printf "Error: 'x' is not a valid torrent file.\n415"; fi ;;
  forbidden) printf 'Forbidden\n403' ;;
  down)      printf '\n000'; exit 7 ;;
  one-breaks) if [[ "$*" == *k1.torrent* ]]; then printf 'Internal Server Error\n500'; else printf 'Ok.\n200'; fi ;;
  proxy)     printf '<html>Bad Gateway</html>\n502' ;;
esac
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$FAKE_LOG"
EOF
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" FAKE_LOG="$T/calls" HOME="$T/home" QBIT_SEND_SETTLE=0
export XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share" XDG_STATE_HOME="$T/home/.local/state"
mkdir -p "$HOME/Downloads"
Q="$ROOT/qbit-send"
D="$HOME/Downloads"
run() { FAKE=$1; export FAKE; shift; : > "$FAKE_LOG"; bash "$Q" "$@" >/dev/null 2>&1; }

# --- helpers (sourced) ---
# shellcheck source=/dev/null
( . "$Q"
  check "classify json success"  '[ "$(classify "{\"success_count\":2}" 200 0)" = sent ]'
  check "classify Ok."           '[ "$(classify Ok. 200 0)" = sent ]'
  check "classify zero success"  '[ "$(classify "{\"success_count\":0,\"failure_count\":1}" 200 0)" = failed ]'
  check "classify conflict"      '[ "$(classify Conflict 409 0)" = already ]'
  check "classify timeout"       '[ "$(classify "" 000 28)" = timeout ]'
  check "classify unreadable"    '[ "$(classify "" 000 26)" = unreadable ]'
  check "classify invalid"       '[ "$(classify "Error: x" 415 0)" = failed ]'
  check "classify down"          '[ "$(classify "" 000 7)" = unreachable ]'
  check "classify proxy error"   '[ "$(classify "Bad Gateway" 502 0)" = unreachable ]'
  check "classify redirect"      '[ "$(classify "" 302 0)" = unreachable ]'
  check "classify login page"    '[ "$(classify "<!DOCTYPE html><html>Sign in" 200 0)" = unreachable ]'
  check "classify forbidden"     '[ "$(classify Forbidden 403 0)" = forbidden ]'
  check "is_torrent case"        'is_torrent a.TORRENT && ! is_torrent a.txt'
  check "unit_path escapes %"    '[ "$(unit_path "/x/50%off")" = "/x/50%%off" ]'
) | tee "$T/sub"; pass=$((pass+$(grep -c '^ok' "$T/sub"))); fail=$((fail+$(grep -c '^FAIL' "$T/sub")))

# --- sending ---
touch "$D/a.torrent" "$D/B.TORRENT" "$D/notes.txt"
run sent
check "sends every .torrent (any case)" '[ -f "$D/sent-torrents/a.torrent" ] && [ -f "$D/sent-torrents/B.TORRENT" ]'
check "leaves other files alone"        '[ -f "$D/notes.txt" ]'
check "uses default URL"                'grep -q "http://localhost:8080/api/v2/torrents/add" "$FAKE_LOG"'
check "no login without a user"         '! grep -q auth/login "$FAKE_LOG"'

touch "$D/c.torrent"; run ok
check "old 'Ok.' reply counts as sent"  '[ -f "$D/sent-torrents/c.torrent" ]'

touch "$D/d.torrent"; run conflict; rc=$?
check "already in qBittorrent counts as sent" '[ -f "$D/sent-torrents/d.torrent" ] && [ $rc -eq 0 ]'
touch "$D/d2.torrent"; run invalid; rc=$?
check "invalid parked in failed"        '[ -f "$D/failed-torrents/d2.torrent" ]'
check "failure gives exit 1"            '[ $rc -eq 1 ]'

touch "$D/Boss,_Do_What;You \"Love\".torrent"; run sent; rc=$?
check "comma, semicolon, quote in name" '[ -f "$D/sent-torrents/Boss,_Do_What;You \"Love\".torrent" ] && [ $rc -eq 0 ]'
check "added started, not stopped"      'grep "torrents/add" "$FAKE_LOG" | grep -q "stopped=false"'
check "no category unless set"          '! grep -q "category=" "$FAKE_LOG"'

touch "$D/s.torrent"; run slow; rc=$?
check "timeout: file stays put, exit 1" '[ -f "$D/s.torrent" ] && [ $rc -eq 1 ]'
check "default timeout 120s"            'grep "torrents/add" "$FAKE_LOG" | grep -q -- "-m 120"'
run conflict
check "retry after timeout: already there -> sent" '[ -f "$D/sent-torrents/s.torrent" ]'

touch "$D/e.torrent"; run down; rc=$?
check "server down: file stays put"     '[ -f "$D/e.torrent" ] && [ $rc -eq 1 ]'
run forbidden
check "403: file stays put"             '[ -f "$D/e.torrent" ]'

run proxy; rc=$?
check "502 from a proxy: file stays put" '[ -f "$D/e.torrent" ] && [ $rc -eq 1 ]'
mkdir -p "$T/k"; touch "$T/k/k1.torrent" "$T/k/k2.torrent"
run one-breaks "$T/k/k1.torrent" "$T/k/k2.torrent"; rc=$?
check "a file that breaks the server does not hold up the next" '[ -f "$T/k/k1.torrent" ] && [ ! -f "$T/k/k2.torrent" ] && [ $rc -eq 1 ]'
run sent "$D/sent-torrents/../a.torrent"; rc=$?
check "a named file that is missing: exit 1" '[ $rc -eq 1 ]'

mkdir -p "$T/other"; touch "$T/other/f.torrent" "$T/other/g.txt"
run sent "$T/other/f.torrent" "$T/other/g.txt"
check "named files are sent"            '[ -f "$D/sent-torrents/f.torrent" ] && [ -f "$T/other/g.txt" ]'
check "watch-folder files untouched when files are named" '[ -f "$D/e.torrent" ]'

if command -v flock >/dev/null; then
  mkdir -p "$T/race"; touch "$T/race/r1.torrent" "$T/race/r2.torrent" "$T/race/r3.torrent"
  : > "$FAKE_LOG"; export FAKE=sent FAKE_DELAY=0.3
  printf 'WATCH_DIR="%s"\nNOTIFY="no"\n' "$T/race" > "$T/race.conf"
  for _ in 1 2; do QBIT_SEND_CONF="$T/race.conf" bash "$Q" >/dev/null 2>&1 & done; wait
  unset FAKE_DELAY
  check "two runs at once send each file once" '[ "$(grep -c "torrents/add" "$FAKE_LOG")" -eq 3 ] && [ -f "$T/race/sent-torrents/r3.torrent" ]'
fi

# --- 0.2.3 ---
rm -f "$D"/*.torrent; touch "$D/first.torrent"; export FAKE_DROP="$D/second.torrent"; run sent; rc=$?; unset FAKE_DROP
check "a torrent saved while another one was being sent goes too" '[ $rc -eq 0 ] && [ -f "$D/sent-torrents/first.torrent" ] && [ -f "$D/sent-torrents/second.torrent" ]'
rm -f "$D/second.torrent.done"; touch "$D/k1.torrent" "$D/k2.torrent"
FAKE=one-breaks; export FAKE; : > "$FAKE_LOG"; timeout 20 bash "$Q" >/dev/null 2>&1; rc=$?
check "a file that stays is tried once per run, not for ever" '[ $rc -eq 1 ] && [ "$(grep -c "k1.torrent" "$FAKE_LOG")" -eq 1 ] && [ -f "$D/k1.torrent" ]'
rm -f "$D/k1.torrent"
printf 'QBIT_USER="u"\nQBIT_PASS="p"\nQBIT_CATEGORY="@tv;hd"\nNOTIFY="no"\n' > "$T/login.conf"
touch "$D/off.torrent"; : > "$XDG_STATE_HOME/qbit-send.log"; export QBIT_SEND_CONF="$T/login.conf"; run login-down; rc=$?
check "server off with a password set: unreachable, not a wrong login" '[ $rc -eq 1 ] && [ -f "$D/off.torrent" ] && grep -q "unreachable" "$XDG_STATE_HOME/qbit-send.log" && ! grep -q "login FAILED" "$XDG_STATE_HOME/qbit-send.log"'
run login-bad; check "a wrong login still says so" 'grep -q "login FAILED" "$XDG_STATE_HOME/qbit-send.log"'
run sent; check "the category goes out as written" 'grep -q -- "--form-string category=@tv;hd" "$FAKE_LOG"'
printf 'SENT_DIR="%s"\nNOTIFY="no"\n' "$T/secret-file/x" > "$T/login.conf"; echo x > "$T/secret-file"
touch "$D/stay.torrent"; run sent; rc=$?; unset QBIT_SEND_CONF
check "sent but could not be moved: said, exit 1" '[ $rc -eq 1 ] && [ -f "$D/stay.torrent" ] && grep -q "could not move stay.torrent" "$XDG_STATE_HOME/qbit-send.log"'
rm -f "$D/stay.torrent"

# --- Claude audit 2026-12-09 ---
echo "PRIVATE KEY" > "$T/secret"; ln -s "$T/secret" "$D/link.torrent"
run sent
check "a link is never sent"            '! grep -q "link.torrent" "$FAKE_LOG" && [ -L "$D/link.torrent" ]'
rm -f "$D/link.torrent"
touch "$D/dup.torrent"; run sent; touch "$D/dup.torrent"; run sent
check "same name twice: both kept"      '[ -f "$D/sent-torrents/dup.torrent" ] && [ -f "$D/sent-torrents/dup (2).torrent" ]'
touch "$D/esc.torrent"; FAKE=invalid FAKE_REPLY_ESC=1 run invalid
check "control characters never reach the log" '! grep -q $'"'"'\e'"'"' "$XDG_STATE_HOME/qbit-send.log"'
mkdir -p "$XDG_CONFIG_HOME"; printf 'QBIT_URL="https://u:SECRETPW@qbit.example.com"\n' > "$XDG_CONFIG_HOME/qbit-send.conf"
touch "$D/ui.torrent"; run sent; rc=$?
check "login inside QBIT_URL: refused, not logged" '[ $rc -eq 1 ] && [ -f "$D/ui.torrent" ] && ! grep -q SECRETPW "$FAKE_LOG" "$XDG_STATE_HOME/qbit-send.log"'
rm -f "$XDG_CONFIG_HOME/qbit-send.conf"

run sent   # sends the e.torrent left over from the "down" test
run sent
check "nothing to do: no calls"         '[ ! -s "$FAKE_LOG" ]'

# --- settings file + login ---
mkdir -p "$XDG_CONFIG_HOME"
cat > "$XDG_CONFIG_HOME/qbit-send.conf" <<'EOF'
QBIT_URL="https://qbit.example.com:8080/"
QBIT_USER="alice"
QBIT_PASS="s3cret pass"
WATCH_DIR="$HOME/Torrents"
NOTIFY="no"
QBIT_CATEGORY="books"
QBIT_TIMEOUT=45
EOF
mkdir -p "$HOME/Torrents"; touch "$HOME/Torrents/h.torrent"
run sent
check "custom URL, trailing / dropped"  'grep -q "https://qbit.example.com:8080/api/v2/torrents/add" "$FAKE_LOG"'
check "custom watch folder"             '[ -f "$HOME/Torrents/sent-torrents/h.torrent" ]'
check "logs in first"                   'grep -q "auth/login" "$FAKE_LOG"'
check "password via stdin only"         'grep -q "login-pw=s3cret pass" "$FAKE_LOG" && ! grep -v "^login-pw" "$FAKE_LOG" | grep -q s3cret'
check "cookie used for upload"          'grep "torrents/add" "$FAKE_LOG" | grep -q -- "-b "'
check "category sent when set"          'grep "torrents/add" "$FAKE_LOG" | grep -q "category=books"'
check "timeout setting used"            'grep "torrents/add" "$FAKE_LOG" | grep -q -- "-m 45"'
touch "$HOME/Torrents/i.torrent"; run login-bad; rc=$?
check "bad login: nothing sent, exit 1" '[ -f "$HOME/Torrents/i.torrent" ] && [ $rc -eq 1 ] && ! grep -q torrents/add "$FAKE_LOG"'
# qBittorrent 5.2+ answers a good login with 204 and no body, a bad one with 401
run login-401; rc=$?
check "5.2+ bad login (401): nothing sent" '[ -f "$HOME/Torrents/i.torrent" ] && [ $rc -eq 1 ] && ! grep -q torrents/add "$FAKE_LOG"'
run login-204; rc=$?
check "5.2+ good login (204, no body) sends" '[ -f "$HOME/Torrents/sent-torrents/i.torrent" ] && [ $rc -eq 0 ]'

# --- plain http with a password: refused by default (0.2.0), a warning only with QBIT_ALLOW_HTTP=1 ---
LOGF="$XDG_STATE_HOME/qbit-send.log"
# send_with URL [extra conf line]: one file, stderr kept in $T/err, exit code in rc
send_with() {
  sed -i "s|^QBIT_URL=.*|QBIT_URL=\"$1\"|; /^QBIT_REQUIRE_HTTPS=/d; /^QBIT_ALLOW_HTTP=/d" "$XDG_CONFIG_HOME/qbit-send.conf"
  [ -n "${2:-}" ] && echo "$2" >> "$XDG_CONFIG_HOME/qbit-send.conf"
  touch "$HOME/Torrents/w.torrent"; : > "$LOGF"; : > "$FAKE_LOG"
  FAKE=sent bash "$Q" >/dev/null 2>"$T/err"; rc=$?
}
send_with "http://192.0.2.10:8080"
check "http + password to a remote host: refused by default, no login" '[ $rc -eq 1 ] && [ -f "$HOME/Torrents/w.torrent" ] && [ ! -s "$FAKE_LOG" ] && grep -q "QBIT_ALLOW_HTTP" "$T/err" && grep -q "REFUSED" "$LOGF"'
send_with "http://192.0.2.10:8080" 'QBIT_ALLOW_HTTP=1'
check "QBIT_ALLOW_HTTP=1: warns" 'grep -qi "warning.*plain http" "$T/err" && grep -qi "warning.*plain http" "$LOGF"'
check "QBIT_ALLOW_HTTP=1: sends" '[ $rc -eq 0 ] && [ -f "$HOME/Torrents/sent-torrents/w.torrent" ]'
send_with "https://qbit.example.com"
check "https: no warning, sends"          '[ $rc -eq 0 ] && [ ! -s "$T/err" ] && [ -f "$HOME/Torrents/sent-torrents/w.torrent" ]'
for u in "http://localhost:8080" "http://127.0.0.1:8080" "http://[::1]:8080" "HTTP://LocalHost"; do
  send_with "$u"
  check "loopback $u: no warning, sends"  '[ $rc -eq 0 ] && [ ! -s "$T/err" ]'
done
send_with "http://user@localhost.evil.example:8080"
check "lookalike host refused"            '[ $rc -eq 1 ] && [ ! -s "$FAKE_LOG" ]'
for u in "http://127.example.com:8080" "http://127.0.0.1.example.com:8080"; do   # 2026-12-09 audit: "127.*" glob
  send_with "$u"
  check "name starting with 127 ($u): refused" '[ $rc -eq 1 ] && [ ! -s "$FAKE_LOG" ]'
done
sed -i '/^QBIT_USER=/d; /^QBIT_PASS=/d' "$XDG_CONFIG_HOME/qbit-send.conf"
send_with "http://192.0.2.10:8080"
check "no password: http is fine"         '[ $rc -eq 0 ] && [ ! -s "$T/err" ]'
rm -f "$XDG_CONFIG_HOME/qbit-send.conf"

# --- install / uninstall ---
run sent --install
U="$XDG_CONFIG_HOME/systemd/user"
check "path unit watches Downloads"     'grep -qx "PathChanged=$D" "$U/qbit-send.path"'
check "service runs this script"        'grep -q "ExecStart=\"$(readlink -f "$Q")\"" "$U/qbit-send.service"'
check "watcher enabled"                 'grep -q "enable --now qbit-send.path" "$FAKE_LOG"'
check "Dolphin action executable"       '[ -x "$XDG_DATA_HOME/kio/servicemenus/qbit-send.desktop" ]'
check "Dolphin action for torrents"     'grep -q "MimeType=application/x-bittorrent;" "$XDG_DATA_HOME/kio/servicemenus/qbit-send.desktop"'
check "Nautilus script executable"      '[ -x "$XDG_DATA_HOME/nautilus/scripts/Send to qBittorrent" ]'
bash -n "$XDG_DATA_HOME/nautilus/scripts/Send to qBittorrent" && ok "Nautilus script syntax" || bad "Nautilus script syntax"
check "Nautilus script: names are not patterns" 'grep -q "^set -f;" "$XDG_DATA_HOME/nautilus/scripts/Send to qBittorrent"'
run sent --uninstall
check "uninstall removes everything"    '[ ! -e "$U/qbit-send.path" ] && [ ! -e "$U/qbit-send.service" ] && [ ! -e "$XDG_DATA_HOME/kio/servicemenus/qbit-send.desktop" ] && [ ! -e "$XDG_DATA_HOME/nautilus/scripts/Send to qBittorrent" ]'
check "--version"                       '[ "$(bash "$Q" --version)" = "qbit-send $(sed -n "s/^VERSION=\"\(.*\)\"/\1/p" "$Q")" ]'
bash "$Q" --bogus >/dev/null 2>&1; rc=$?
check "unknown option exits 2"          '[ $rc -eq 2 ]'

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
