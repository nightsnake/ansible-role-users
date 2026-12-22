#!/bin/bash
# Notify on interactive SSH login. sudo/su escalation and batching are handled
# by /usr/local/bin/login-notify via PAM; here we only react to a plain SSH
# login shell (no sudo/su context).
if [ -n "$SSH_CLIENT" ] && [ -z "$SUDO_USER" ] && [ -z "$PAM_SERVICE" ]; then
    /usr/local/bin/login-notify ssh
fi
