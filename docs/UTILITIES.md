# Utility & Helper Scripts

This file documents the administrative and helper scripts used to manage and interact with the Ansible Secrets system.

## 1. Administrative Scripts

These scripts are used by administrators to manage the secret deployment process.

### `add-secret.sh`

**Purpose:** This script securely encrypts and adds a new secret to the Ansible Secrets system. It automates creating a GPG-encrypted password file, using the correct GPG passphrase from Ansible Vault. The script eliminates common errors from manual typos or hidden characters.

**Installation:**

This script is designed to be run from within the Ansible project directory.

- Create the file /opt/ansible_secrets/add-secret.sh
- Add the source code below to the file.
- Make it executable. It should be owned by an administrator (e.g., flengyel).
  
```bash
sudo chown 'flengyel:domain users' /opt/ansible_secrets/add-secret.sh
sudo chmod 750 /opt/ansible_secrets/add-secret.sh
```

**Source Code:**

```bash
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
```

### Usage

Must be run from within the Ansible project directory

```bash
cd /opt/ansible_secrets
./add-secret.sh new_secret_name
```

### Script logic

#### Configuration

The script relies on four hardcoded path variables that define the structure of your Ansible project:

- `ANSIBLE_PROJECT_DIR`: Set to `/opt/ansible_secrets`.
- `FILES_DIR`: The subdirectory for encrypted files, `${ANSIBLE_PROJECT_DIR}/files`.
- `VAULT_FILE`: The path to the Ansible Vault file containing the GPG passphrase, `${ANSIBLE_PROJECT_DIR}/group_vars/all/vault.yml`.
- `VENV_PATH`: The path to the Python virtual environment's activation script, `${ANSIBLE_PROJECT_DIR}/venv/bin/activate`.

#### Input Validation

Before performing any actions, the script runs several critical checks:

1. **Argument & Name Validation:** It verifies that exactly one argument (the secret's name) is provided and that it matches `^[a-zA-Z0-9._-]+$` without `..` to prevent path traversal.
2. **Environment Check:** It confirms that the Ansible project directory, the vault file, the vault password file, and the Python virtual environment all exist at their configured paths.
3. **Secure Prompt:** It securely prompts the administrator to enter the secret value with `read -rsp` (raw mode, preserving backslashes, not echoed to screen) and ensures it is not empty.
4. **Overwrite Protection:** If an encrypted file for that secret name already exists, the script asks for explicit confirmation before overwriting it.

The script proceeds as follows:

1. **Activate Environment:** It activates the Python virtual environment to ensure `ansible-vault` and PyYAML are available.
2. **Retrieve GPG Passphrase:** It uses `ansible-vault view` to securely read `app_gpg_passphrase` from the vault file in memory and parses the YAML with Python's `yaml.safe_load`.
3. **Encrypt the Secret:** It pipes the new secret directly into `gpg`'s standard input so the plaintext secret never touches disk.
   - It supplies the GPG passphrase via `--pinentry-mode loopback --passphrase-fd 3` (never on the command line where `ps` could expose it).
   - The encryption uses the `AES256` cipher.
   - The final encrypted content is written to `<secret_name>_secret.txt.gpg` in the `files/` directory.
4. **Set Ownership & Permissions:** Upon successful encryption, it moves the file into place and uses `sudo` to set ownership to `service_account:appsecretaccess` and mode `0640`.
5. **Deactivate Environment:** The script deactivates the virtual environment and cleans up temporary files and secret variables via an `EXIT` trap.

### `secure-app.sh`

**Purpose:** This script applies the standard production ownership (`service_account:appsecretaccess`) and permissions (`0750`) to an application script. It includes validation to ensure it is only run on `.sh` or `.py` files.

**Installation:**

This is a general-purpose utility and should be placed in a system-wide binary path.

- Create the file `/usr/local/bin/secure-app.sh`
- Add the source code below to the file.
- Make it executable: 

```bash
sudo chmod 755 /usr/local/bin/secure-app.sh
```

**Source Code:**

```bash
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
```

### Usage

```bash
# Must be run by an administrator with sudo privileges.
sudo /usr/local/bin/secure-app.sh /path/to/your/application_script.py
```

## 2. Runtime Helper Modules & Scripts

These are the scripts and modules used by your application scripts at runtime to retrieve secrets and establish connections. They are installed in `/usr/local/lib/ansible_secret_helpers/` and `/usr/local/bin/`.

### `secret_retriever.py`

**Purpose:** Provides the low-level `get_secret()` function for Python scripts to retrieve secrets. This is the foundation for the other helpers.

**Installation:**

- Create the file `/usr/local/lib/ansible_secret_helpers/secret_retriever.py`.

- Add the source code below.

- Set permissions: `sudo chmod 0640 /usr/local/lib/ansible_secret_helpers/secret_retriever.py` and ensure the parent directory has correct ownership (`service_account:appsecretaccess`) and permissions (`0750`).

**Source Code:**

```python
# /usr/local/lib/ansible_secret_helpers/secret_retriever.py
import os
import re
import subprocess

SECRETS_DIR = "/opt/credential_store"
GPG_PASSPHRASE_FILE = os.path.join(SECRETS_DIR, ".gpg_passphrase")
_SECRET_NAME_RE = re.compile(r"^[a-zA-Z0-9._-]+$")


def get_secret(secret_name: str) -> str:
    """Retrieve a decrypted secret for a given secret name.

    Raises:
        ValueError: If secret_name contains invalid characters or path traversal.
        FileNotFoundError: If the encrypted secret file does not exist.
        PermissionError: If the encrypted secret or passphrase file is unreadable.
        RuntimeError: If gpg is missing or decryption fails.
    """
    if not secret_name or not _SECRET_NAME_RE.match(secret_name) or ".." in secret_name:
        raise ValueError(f"Invalid secret name: {secret_name!r}")

    enc_file = os.path.join(SECRETS_DIR, f"{secret_name}_secret.txt.gpg")
    if not os.path.exists(enc_file):
        raise FileNotFoundError(f"Encrypted secret for '{secret_name}' not found.")
    if not os.access(enc_file, os.R_OK):
        raise PermissionError(f"Encrypted secret for '{secret_name}' is not readable.")
    if not os.access(GPG_PASSPHRASE_FILE, os.R_OK):
        raise PermissionError("GPG passphrase file is not found or not readable.")

    cmd = [
        "gpg", "--batch", "--quiet", "--yes",
        "--pinentry-mode", "loopback",
        "--passphrase-file", GPG_PASSPHRASE_FILE,
        "--decrypt", enc_file,
    ]

    try:
        result = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=True,
        )
        return result.stdout.rstrip("\r\n")
    except subprocess.CalledProcessError as e:
        raise RuntimeError(f"GPG decryption failed for '{secret_name}': {e.stderr}") from e
    except FileNotFoundError as e:
        raise RuntimeError("gpg command not found. Is GnuPG installed?") from e
```

### `connection_helpers.py`

**Purpose:** Provides high-level, reusable functions for establishing database and LDAP connections using secrets from the credential store. TLS certificate verification is enabled by default (with optional `ca_certs_file`, `validate_cert`, and `use_ssl` arguments), credentials are safely escaped via `sqlalchemy.engine.URL.create()`, and failures raise exceptions rather than exiting the process.

**Installation:**

- Create the file `/usr/local/lib/ansible_secret_helpers/connection_helpers.py`.
- Add the source code below.
- Set permissions: `sudo chmod 0640 /usr/local/lib/ansible_secret_helpers/connection_helpers.py`.

**Source Code:**

```python
# /usr/local/lib/ansible_secret_helpers/connection_helpers.py
import ssl
import sqlalchemy
from sqlalchemy.engine import URL
import ldap3
from ldap3 import Server, Connection, ALL, Tls  # Requires ldap3 library

try:
    from . import secret_retriever
except ImportError:
    import secret_retriever


def _build_tls(validate_cert=True, ca_certs_file=None):
    """Build an ldap3 Tls object with certificate validation enabled by default."""
    validate = ssl.CERT_REQUIRED if validate_cert else ssl.CERT_NONE
    return Tls(validate=validate, ca_certs_file=ca_certs_file)


def create_ldap_connection(
    ldap_server,
    user_secret,
    pswd_secret,
    ca_certs_file=None,
    validate_cert=True,
):
    """Retrieve credentials and establish a secure LDAPS connection.

    Returns a bound ldap3 Connection object. Raises on failure.
    """
    oud_user = None
    oud_pswd = None
    oud = None
    try:
        oud_user = secret_retriever.get_secret(user_secret)
        oud_pswd = secret_retriever.get_secret(pswd_secret)

        tls = _build_tls(validate_cert=validate_cert, ca_certs_file=ca_certs_file)
        srv = Server(ldap_server, port=636, get_info=ALL, use_ssl=True, tls=tls)
        oud = Connection(srv, user=oud_user, password=oud_pswd, auto_bind=True)

        if not oud.bound:
            raise ConnectionError(f"Error: cannot bind to {ldap_server}")

        return oud
    except Exception:
        if oud and oud.bound:
            oud.unbind()
        raise
    finally:
        # Drop local references to credentials (note: Python strings are immutable).
        oud_user = None
        oud_pswd = None


def create_db_connection(
    dbhost,
    dbport,
    dbsid,
    user_secret,
    pswd_secret,
    engine_only=False,
):
    """Retrieve credentials and create a SQLAlchemy Oracle engine (and optional connection).

    - If engine_only is True, returns only the SQLAlchemy engine.
    - If engine_only is False (default), returns a tuple of (engine, connection).
    Raises on failure.
    """
    db_user = None
    db_pswd = None
    engine = None
    conn = None
    try:
        db_user = secret_retriever.get_secret(user_secret)
        if not db_user:
            raise RuntimeError(f"Retrieved empty username secret for '{user_secret}'")

        db_pswd = secret_retriever.get_secret(pswd_secret)
        if not db_pswd:
            raise RuntimeError(f"Retrieved empty password for '{pswd_secret}'")

        # URL.create properly escapes special characters in credentials and
        # masks passwords in string representations/logs.
        connect_url = URL.create(
            drivername="oracle+cx_oracle",
            username=db_user,
            password=db_pswd,
            host=dbhost,
            port=int(dbport),
            query={"service_name": dbsid},
        )

        engine = sqlalchemy.create_engine(connect_url, max_identifier_length=128)

        if engine_only:
            return engine
        conn = engine.connect()
        return engine, conn
    except Exception:
        if conn:
            conn.close()
        if engine:
            engine.dispose()
        raise
    finally:
        db_user = None
        db_pswd = None


def create_ntlm_connection(
    server_address,
    user_secret,
    pswd_secret,
    use_ssl=True,
    ca_certs_file=None,
    validate_cert=True,
):
    """Retrieve credentials and establish an NTLM-authenticated LDAP connection.

    Typically used for Microsoft Active Directory. Assumes user_secret stores
    the full NTLM-formatted username (e.g., 'DOMAIN\\user'). Uses LDAPS with
    certificate verification by default.

    Returns a bound ldap3 Connection object. Raises on failure.
    """
    ntlm_user = None
    ntlm_pswd = None
    conn = None
    try:
        ntlm_user = secret_retriever.get_secret(user_secret)
        ntlm_pswd = secret_retriever.get_secret(pswd_secret)

        tls = _build_tls(validate_cert=validate_cert, ca_certs_file=ca_certs_file) if use_ssl else None
        server = ldap3.Server(server_address, get_info=ldap3.ALL, use_ssl=use_ssl, tls=tls)
        conn = ldap3.Connection(
            server,
            user=ntlm_user,
            password=ntlm_pswd,
            authentication=ldap3.NTLM,
            auto_bind=True,
        )

        if not conn.bound:
            raise ldap3.core.exceptions.LDAPBindError(
                f"NTLM bind failed for user {ntlm_user}"
            )

        return conn
    except Exception:
        if conn and conn.bound:
            conn.unbind()
        raise
    finally:
        ntlm_user = None
        ntlm_pswd = None
```

### `get_secret.sh` (for Bash scripts)

**Purpose:** Takes a secret name as an argument and prints the decrypted secret to standard output.

**Installation:**

See `INSTALLATION.md` for details.
