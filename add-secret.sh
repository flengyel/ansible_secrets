#!/bin/bash
#
# add-secret.sh - A script to securely encrypt and add a new secret
# to the Ansible Secrets project.
#
# This script automates the process of creating a GPG-encrypted password file,
# ensuring the correct GPG passphrase from Ansible Vault is used, which
# eliminates common errors from typos or hidden characters.
#
# Usage: ./add-secret.sh <secret_name>
#   Example: ./add-secret.sh mfa_db
#
# The script will prompt for the password to be encrypted.

set -euo pipefail

# --- Configuration ---
# The root directory of your Ansible deployment project.
# The script must be run from a location that can access this path.
ANSIBLE_PROJECT_DIR="/opt/ansible_secrets"
FILES_DIR="${ANSIBLE_PROJECT_DIR}/files"
VAULT_FILE="${ANSIBLE_PROJECT_DIR}/group_vars/all/vault.yml"
VAULT_PASS_FILE="${ANSIBLE_PROJECT_DIR}/.ansible_vault_password"
VENV_PATH="${ANSIBLE_PROJECT_DIR}/venv/bin/activate"
TEMP_FILE=""

cleanup() {
  if [[ -n "${TEMP_FILE:-}" ]]; then
    rm -f "${TEMP_FILE}"
  fi
  unset SECRET GPG_PASSPHRASE || true
}
trap cleanup EXIT

# --- Input Validation ---

# 1. Check if exactly one argument (the secret name) was provided.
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

OUTPUT_FILE="${FILES_DIR}/${SECRET_NAME}_secret.txt.gpg"

# 2. Check if required directories and files exist.
if [[ ! -d "${ANSIBLE_PROJECT_DIR}" ]]; then
  echo "Error: Ansible project directory not found at '${ANSIBLE_PROJECT_DIR}'" >&2
  exit 1
fi
if [[ ! -f "${VAULT_FILE}" ]]; then
  echo "Error: Ansible Vault file not found at '${VAULT_FILE}'" >&2
  exit 1
fi
if [[ ! -f "${VAULT_PASS_FILE}" ]]; then
  echo "Error: Vault password file not found at '${VAULT_PASS_FILE}'" >&2
  exit 1
fi
if [[ ! -f "${VENV_PATH}" ]]; then
  echo "Error: Python virtual environment not found at '${VENV_PATH}'" >&2
  exit 1
fi

# 3. Prompt for the secret password securely (raw mode, not echoed to screen).
read -rsp "Enter the secret for '${SECRET_NAME}': " SECRET
echo

if [[ -z "${SECRET}" ]]; then
  echo "Error: Secret cannot be empty." >&2
  exit 1
fi

# 4. If the output file already exists, ask for confirmation to overwrite.
if [[ -f "${OUTPUT_FILE}" ]]; then
  read -p "Warning: '${OUTPUT_FILE}' already exists. Overwrite? (y/N) " -n 1 -r
  echo
  if [[ ! "${REPLY}" =~ ^[Yy]$ ]]; then
    echo "Operation cancelled."
    exit 1
  fi
fi

# --- Main Logic ---

echo "--> Activating virtual environment..."
source "${VENV_PATH}"

echo "--> Retrieving GPG passphrase securely from Ansible Vault..."
# Use the vault password file explicitly and parse YAML safely with PyYAML.
GPG_PASSPHRASE="$(
  ansible-vault view "${VAULT_FILE}" --vault-password-file "${VAULT_PASS_FILE}" \
    | python3 -c 'import sys, yaml; data = yaml.safe_load(sys.stdin) or {}; val = data.get("app_gpg_passphrase", ""); sys.stdout.write("" if val is None else str(val))'
)"

if [[ -z "${GPG_PASSPHRASE}" ]]; then
  echo "Error: Failed to retrieve GPG passphrase from vault. Check vault password or file content." >&2
  exit 1
fi

TEMP_FILE="$(mktemp /tmp/add-secret.XXXXXX)"

echo "--> Encrypting new secret for '${SECRET_NAME}'..."
# Pipe the secret directly into GPG stdin so plaintext never touches disk, and
# pass the passphrase via a dedicated file descriptor (never on the command line).
if printf '%s' "${SECRET}" | gpg --batch --yes --symmetric --cipher-algo AES256 \
    --pinentry-mode loopback \
    --passphrase-fd 3 \
    --output "${TEMP_FILE}" \
    3< <(printf '%s\n' "${GPG_PASSPHRASE}"); then
  echo "Success! Encrypted secret created in temporary file."
  echo "--> Moving secret to final destination and setting permissions..."
  sudo mv "${TEMP_FILE}" "${OUTPUT_FILE}"
  sudo chown service_account:appsecretaccess "${OUTPUT_FILE}"
  sudo chmod 640 "${OUTPUT_FILE}"
  echo "--> Permissions set to 640 (-rw-r-----)"
  echo "--> Final file at: ${OUTPUT_FILE}"
else
  echo "Error: GPG encryption failed." >&2
  exit 1
fi

# Deactivate the virtual environment.
deactivate

echo "--> Done."
