#!/usr/bin/env bash
# Puts the notes server on the always-on home server and (re)starts it.
# Usage: bash server/deploy.sh   (set CHALK_SSH=user@host in server/deploy.local.sh, gitignored)
set -e
cd "$(dirname "$0")"
[ -f deploy.local.sh ] && . ./deploy.local.sh
HOST=${CHALK_SSH:?set CHALK_SSH=user@host in server/deploy.local.sh}
tar czf - --exclude=data --exclude=token.txt --exclude=config.json --exclude='*_key.txt' --exclude=__pycache__ \
  --exclude=deploy.local.sh --exclude=ci-config.json --exclude=ci-data . |
  ssh "$HOST" 'mkdir -p ~/chalk-server && tar xzf - -C ~/chalk-server'
# the Groq key for fast transcription on the phone (groq_key.txt, gitignored) goes over ssh, never in git
if [ -s groq_key.txt ]; then ssh "$HOST" 'umask 077; cat > ~/chalk-server/groq_key.txt' < groq_key.txt; fi
ssh "$HOST" 'set -e; cd ~/chalk-server
  [ -f config.json ] || cp config.example.json config.json
  mkdir -p ~/.config/systemd/user && cp nijika/chalk.service ~/.config/systemd/user/chalk.service
  systemctl --user daemon-reload && systemctl --user enable --now chalk >/dev/null 2>&1
  systemctl --user restart chalk; sleep 2; systemctl --user is-active chalk
  curl -sf http://127.0.0.1:8795/api/ping'
echo
