#!/bin/sh
# Moves finished uploads from inbox/ to keep/ and sends a copy to B2. See compose.yaml
# for the layout.
set -u
umask 077
cd /data || exit 1
mkdir -p inbox keep queue || exit 1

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

n=0
while :; do
  # Uploads still arriving are named .sftpgo-upload.*
  find inbox -type f ! -name '.sftpgo-upload.*' | while IFS= read -r f; do
    p=${f#inbox/}
    mkdir -p "$(dirname "keep/$p")" "$(dirname "queue/$p")" &&
      ln -f "$f" "queue/$p" && mv -f "$f" "keep/$p" && echo "received $p"
  done
  # Hourly: drop what is past KEEP_DAYS, uploads that broke off, and old empty folders.
  if [ $((n % 3600)) -eq 0 ]; then
    find keep -type f -mtime +"$KEEP_DAYS" -delete
    find inbox -type f -name '.sftpgo-upload.*' -mmin +60 -delete
    find keep inbox queue -mindepth 1 -type d -mmin +1440 -empty -delete
  fi
  n=$((n + 1))
  sleep 1
done
