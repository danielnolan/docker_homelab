#!/bin/sh
# Sorts finished uploads from inbox/: to B2 and keep/ when away, to home/ otherwise. See
# compose.yaml for the layout.
set -u
umask 077
cd /data || exit 1
mkdir -p inbox keep home queue || exit 1

# The rclone remote, built from env so there is no config file with the key in it.
export RCLONE_CONFIG_B2_TYPE=b2
RCLONE_CONFIG_B2_ACCOUNT=$(cat /run/secrets/B2_KEY_ID) || exit 1
RCLONE_CONFIG_B2_KEY=$(cat /run/secrets/B2_APP_KEY) || exit 1
export RCLONE_CONFIG_B2_ACCOUNT RCLONE_CONFIG_B2_KEY

# Encrypts contents and names on the way to the bucket.
export RCLONE_CONFIG_CLIPS_TYPE=crypt
export RCLONE_CONFIG_CLIPS_REMOTE="b2:$B2_BUCKET"
RCLONE_CONFIG_CLIPS_PASSWORD=$(rclone obscure - < /run/secrets/B2_CRYPT_PASSWORD) || exit 1
export RCLONE_CONFIG_CLIPS_PASSWORD

# Home Assistant's API, read with rclone too: its web requests can carry the token
# without showing it in the host's process list, as an argument to wget would.
export RCLONE_CONFIG_HA_TYPE=http
export RCLONE_CONFIG_HA_URL="$HA_URL/api/states/"
export RCLONE_CONFIG_HA_NO_HEAD=true
RCLONE_CONFIG_HA_HEADERS="Authorization,Bearer $(cat /run/secrets/HA_TOKEN)"
export RCLONE_CONFIG_HA_HEADERS

# rclone removes each file from the queue once it has arrived and leaves it there if
# not, so the next round retries it. --no-check-dest: every file is new, and the key
# can't list the bucket. Runs beside the loop below, so a slow upload never holds up
# the next picture.
send() {
  while :; do
    if [ -n "$(find queue -type f | head -n 1)" ]; then
      if ! rclone move queue clips: --config /dev/null --no-check-dest \
        --retries 1 --contimeout 10s --timeout 60s --stats 0 -v; then
        echo "B2 upload failed, next try in 30 s"
        sleep 30
      fi
    fi
    sleep 1
  done
}
send &

# True only when Home Assistant clearly says someone is home. Anything else (HA down,
# no answer in 3 s, bad token, unknown state) counts as away, so the clip is sent.
someone_home() {
  [ -n "$MODE_ENTITY" ] || return 1
  mode=$(rclone cat "ha:$MODE_ENTITY" --config /dev/null --retries 1 --low-level-retries 1 \
    --contimeout 3s --timeout 3s |
    sed -n 's/.*"state": *"\([^"]*\)".*/\1/p')
  case " $HOME_STATES " in
    *" ${mode:-unknown} "*) return 0 ;;
  esac
  return 1
}

# Hub file names look like "Front Door Camera_05_<hub>_<time>.jpg". The rename at the end
# means Home Assistant never sees a half-written picture.
share_still() {
  [ -w /stills ] || return 0
  cam=$(basename "$1" .jpg | sed 's/_[0-9][0-9]_.*//' | tr 'A-Z' 'a-z' | tr -cs 'a-z0-9\n' '_')
  cp "$1" /stills/.new && mv -f /stills/.new "/stills/$cam.jpg"
}

n=0
while :; do
  # Uploads still arriving are named .sftpgo-upload.*
  find inbox -type f ! -name '.sftpgo-upload.*' | while IFS= read -r f; do
    p=${f#inbox/}
    case $f in *.jpg) share_still "$f" ;; esac
    if someone_home; then
      mkdir -p "$(dirname "home/$p")" && mv -f "$f" "home/$p" &&
        echo "received $p (mode: $mode, kept local)"
    else
      mkdir -p "$(dirname "keep/$p")" "$(dirname "queue/$p")" &&
        ln -f "$f" "queue/$p" && mv -f "$f" "keep/$p" &&
        echo "received $p (mode: ${mode:-unknown}, sending to B2)"
    fi
  done
  # Hourly: drop what is past its days, uploads that broke off, and old empty folders.
  if [ $((n % 3600)) -eq 0 ]; then
    find keep -type f -mmin +$((KEEP_DAYS * 1440)) -delete
    find home -type f -mmin +$((HOME_KEEP_DAYS * 1440)) -delete
    find inbox -type f -name '.sftpgo-upload.*' -mmin +60 -delete
    find keep home inbox queue -mindepth 1 -type d -mmin +1440 -empty -delete
  fi
  n=$((n + 1))
  sleep 1
done
