#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <secret_name>" >&2
  echo "Example: $0 oracle_db" >&2
  exit 1
fi

SECRET_NAME="$1"

# Validate secret name to prevent path traversal.
if [[ ! "${SECRET_NAME}" =~ ^[a-zA-Z0-9._-]+$ || "${SECRET_NAME}" == *".."* ]]; then
  echo "Error: Invalid secret name '${SECRET_NAME}'." >&2
  exit 1
fi

SECRETS_DIR="/opt/credential_store"
ENC_FILE="${SECRETS_DIR}/${SECRET_NAME}_secret.txt.gpg"
GPG_PASSPHRASE_FILE="${SECRETS_DIR}/.gpg_passphrase"

if [[ ! -r "${ENC_FILE}" ]]; then
  echo "Error: Encrypted secret for '${SECRET_NAME}' not found or not readable." >&2
  exit 1
fi

if [[ ! -r "${GPG_PASSPHRASE_FILE}" ]]; then
  echo "Error: GPG passphrase file not found or not readable." >&2
  exit 1
fi

# Decrypt and print the secret to stdout.
gpg --batch --quiet --yes \
  --pinentry-mode loopback \
  --passphrase-file "${GPG_PASSPHRASE_FILE}" \
  --decrypt "${ENC_FILE}" 2>/dev/null

