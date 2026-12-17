#!/bin/bash
set -euo pipefail

# --- Input Validation ---

# 1. Check if exactly one argument was provided.
if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <path_to_script>" >&2
  exit 1
fi

SCRIPT_PATH="$1"

# 2. Check that the path is a regular file and not a symlink.
if [[ -L "${SCRIPT_PATH}" || ! -f "${SCRIPT_PATH}" ]]; then
  echo "Error: Regular file not found at '${SCRIPT_PATH}'" >&2
  exit 1
fi

# 3. Check the file extension (require a dot before the extension).
if [[ "${SCRIPT_PATH}" != *.* ]]; then
  echo "Error: Invalid file type. Script only supports '.sh' or '.py' extensions." >&2
  exit 1
fi
extension="${SCRIPT_PATH##*.}"

case "${extension}" in
  sh|py)
    echo "Valid extension (.${extension}) found. Securing script..."
    ;;
  *)
    echo "Error: Invalid file type. Script only supports '.sh' or '.py' extensions." >&2
    exit 1
    ;;
esac

# --- Main Logic ---

echo "Setting ownership to service_account:appsecretaccess on '${SCRIPT_PATH}'"
sudo chown service_account:appsecretaccess "${SCRIPT_PATH}"

echo "Setting permissions to 0750 on '${SCRIPT_PATH}'"
sudo chmod 0750 "${SCRIPT_PATH}"

echo "Done."

