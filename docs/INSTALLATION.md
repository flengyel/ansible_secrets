# Installation Guide: Secure Credential Management with GPG and Ansible Vault

This guide will walk through the setup of the Ansible Secrets project, secret encryption, the Ansible playbook for local deployment, and finally, the integration with Bash and Python scripts.

**Placeholders Used in This Guide (REPLACE WITH YOUR ACTUAL VALUES):**

- **Application Passwords:**
  1. LDAP DM Password: `Ldap&DmP@sswOrd!2025`
  2. LDAP RO Password: `LdapR0nlyP@sswOrd`
  3. Oracle DB Password: `S3cureOracle!P@ss`
- **Single GPG Passphrase (to encrypt above passwords):** Generated automatically by `setup.sh` (64 characters) and stored encrypted in `/opt/ansible_secrets/group_vars/all/vault.yml`.
- **Ansible Vault Password (to protect the GPG passphrase):** Generated automatically by `setup.sh` (48 characters) and stored in `/opt/ansible_secrets/.ansible_vault_password` (mode `0600`).
- **Project & Secret Directories:**
  1. Ansible Project: `/opt/ansible_secrets`
  2. Deployed Secrets: `/opt/credential_store`
- **Users & Groups:**
  1. Service User: `service_account`
  2. Access Group: `appsecretaccess`
  3. Admin User (you): your current login user (the user who runs `./setup.sh`), e.g., `flengyel`

## Recommended: Automated Setup (setup.sh)

`setup.sh` is the preferred installation method. It automates Sections 1–3.2 below and installs the runtime helpers system-wide.

### Prerequisites

Install the small set of system prerequisites (if they are not already present):

**RHEL / Fedora:**

```bash
sudo dnf install python3 gnupg2 openssl rsync -y
```

**Debian / Ubuntu:**

```bash
sudo apt-get update
sudo apt-get install -y python3 python3-venv python3-pip gnupg openssl rsync
```

### Run the installer

From the **repository root** on the target host:

```bash
./setup.sh
```

The script will prompt only for your **sudo** password (when required). It will **not** prompt you for an Ansible Vault password or a GPG passphrase; both are generated automatically (**48 characters** for the vault password and **64 characters** for the GPG passphrase).

### What setup.sh creates/installs

- Admin toolkit at `/opt/ansible_secrets` (including `venv/`, `ansible.cfg`, `inventory`, playbook, tasks, and `add-secret.sh`)
- `/opt/ansible_secrets/.ansible_vault_password` (mode `0600`)
- `/opt/ansible_secrets/group_vars/all/vault.yml` (encrypted; mode `0640`) containing `app_gpg_passphrase`
- Preserves existing `.ansible_vault_password`, `vault.yml`, `ansible.cfg`, `inventory`, and `deploy_secrets.yml` if re-run
- Runtime helpers:
  - `/usr/local/bin/get_secret.sh` (mode `0750`, owner `service_account:appsecretaccess`)
  - `/usr/local/bin/secure-app.sh` (mode `0755`, owner `root:root`)
  - `/usr/local/lib/ansible_secret_helpers/` (dir `0750`, files `0640`, owner `service_account:appsecretaccess`)

If `setup.sh` adds you to the `appsecretaccess` group, you must **log out and log back in** before the new permissions apply.

After `setup.sh`, continue at:
- **Section 3.3** (create encrypted secrets in `/opt/ansible_secrets/files/`)
- **Section 4** (run the playbook to populate `/opt/credential_store/`)

## Directory Structure Diagram

```plaintext
/
├── opt/
│   ├── ansible_secrets/      (Admin Toolkit: for deployment only)
│   │   ├── ansible.cfg
│   │   ├── deploy_secrets.yml
│   │   ├── inventory
│   │   ├── venv/               (Python venv for admin tooling)
│   │   ├── .ansible_vault_password
│   │   ├── add-secret.sh         (Admin utility script)
│   │   ├── files/
│   │   │   └── *.txt.gpg         (Source GPG-encrypted secrets)
│   │   ├── group_vars/
│   │   │   └── all/
│   │   │       └── vault.yml     (Ansible Vault with GPG passphrase)
│   │   └── tasks/
│   │       └── setup.yml
│   │
│   └── credential_store/       (Runtime Secrets: for application use)
│       ├── .gpg_passphrase
│       └── *.txt.gpg           (Deployed GPG-encrypted secrets)
│
└── usr/
    └── local/
        ├── bin/
        │   ├── get_secret.sh     (Runtime helper for Bash)
        │   └── secure-app.sh     (Admin utility script)
        │
        └── lib/
            └── ansible_secret_helpers/ (Runtime helpers for Python)
                ├── secret_retriever.py
                └── connection_helpers.py
```

## Section 1: Initial Server Setup

> If you ran `./setup.sh`, you can skip Sections 1–3.2 and continue at **Section 3.3** and **Section 4**.


These steps prepare the server environment with the necessary users, groups, and software.

### 1.1. Create Users and Groups

Run these commands on your server as a user with `sudo` privileges.

```bash
# Create the dedicated service user
sudo useradd --system --shell /sbin/nologin --comment "Service account for Bash and Python apps" service_account

# Create the dedicated access group
sudo groupadd --system appsecretaccess

# Add the service user to the access group
sudo usermod -aG appsecretaccess service_account

# Add yourself and any other required users to the access group
sudo usermod -aG appsecretaccess flengyel
# sudo usermod -aG appsecretaccess otheruser1

# IMPORTANT: Any user you add to the group must log out and log back in
# for their new group membership to take effect.
```

### 1.2. Install Required Software

```bash
# RHEL / Fedora
sudo dnf install python3 gnupg2 openssl rsync -y

# Debian / Ubuntu
sudo apt-get update
sudo apt-get install -y python3 python3-venv python3-pip gnupg openssl rsync

# (Optional) ansible-core system package is not required when using setup.sh (it installs ansible-core into the venv)
```

### 1.3. Set Up Python Virtual Environment & Project Directory

This isolates your Ansible installation.

```bash
# Create and take ownership of the Ansible project directory
sudo mkdir -p /opt/ansible_secrets
sudo chown '<admin_user>:<admin_group>' /opt/ansible_secrets
cd /opt/ansible_secrets

# Create a Python virtual environment inside the project directory
python3 -m venv venv

# Activate the virtual environment
source venv/bin/activate

# Your shell prompt should now start with "(venv)".
# Install Ansible and the GPG library into the active venv.
pip install ansible-core gnupg
```

## Section 2: Ansible Configuration and Playbook

### 2.1. Configure Ansible (`ansible.cfg` and `inventory`)

- Create `/opt/ansible_secrets/ansible.cfg`:

```ini
[defaults]
inventory = ./inventory
vault_password_file = ./.ansible_vault_password

[privilege_escalation]
become = true
become_method = sudo
become_user = root
become_ask_pass = true
```

- Create `/opt/ansible_secrets/inventory`:

```ini
[local_server]
localhost ansible_connection=local ansible_python_interpreter={{ ansible_playbook_python }}
```

### 2.2. Create the Ansible Playbook (`deploy_secrets.yml`)

Create `/opt/ansible_secrets/deploy_secrets.yml`:

``` yaml
- name: Deploy Application Secrets Locally
  hosts: local_server
  vars:
    secrets_target_dir: "/opt/credential_store"
    service_user: "service_account"
    secret_access_group: "appsecretaccess"
    encrypted_secret_files:
      - svc_alpha_secret.txt.gpg
      - svc_beta_secret.txt.gpg
      - db_gamma_secret.txt.gpg
  vars_files:
    - group_vars/all/vault.yml

  tasks:
    - name: Ensure base directories and groups are set up
      ansible.builtin.include_tasks: tasks/setup.yml

    - name: Deploy the single GPG passphrase file from vaulted variable
      ansible.builtin.copy:
        content: "{{ app_gpg_passphrase }}"
        dest: "{{ secrets_target_dir }}/.gpg_passphrase"
        owner: "{{ service_user }}"
        group: "{{ secret_access_group }}"
        mode: '0440'
      no_log: true

    - name: Deploy all encrypted application password files
      ansible.builtin.copy:
        src: "./files/{{ item }}" # From the project's files/ dir
        dest: "{{ secrets_target_dir }}/{{ item }}"
        owner: "{{ service_user }}"
        group: "{{ secret_access_group }}"
        mode: '0440'
      loop: "{{ encrypted_secret_files }}"
```

*Create a supporting task file: `tasks/setup.yml`*:

```bash
mkdir -p /opt/ansible_secrets/tasks
```

Create `/opt/ansible_secrets/tasks/setup.yml`:

```yaml
- name: Ensure the secret access group exists
  ansible.builtin.group:
    name: "{{ secret_access_group }}"
    state: present
    system: true

- name: Ensure service user is part of the secret access group
  ansible.builtin.user:
    name: "{{ service_user }}"
    groups: "{{ secret_access_group }}"
    append: true

- name: Ensure secrets target directory exists with correct permissions
  ansible.builtin.file:
    path: "{{ secrets_target_dir }}"
    state: directory
    owner: "{{ service_user }}"
    group: "{{ secret_access_group }}"
    mode: '0750'
```

## Section 3: Credential and Ansible Vault Preparation

This section covers the creation of the Ansible Vault to protect 
the master GPG passphrase,  the installation of the `add-secret.sh` 
helper script, and finally, the secure creation of  your encrypted 
application secrets.

### 3.1. Prepare the Ansible Vault

> If you ran `./setup.sh`, this section is already complete: `.ansible_vault_password` (48 chars) and the encrypted `group_vars/all/vault.yml` (64-char GPG passphrase) are created automatically.



First, we create the Ansible Vault. This encrypted file will hold the single GPG passphrase  
that is used to encrypt all of your individual application secrets.

```bash
# Ensure you are in the project root (/opt/ansible_secrets) and the venv is active
cd /opt/ansible_secrets
source venv/bin/activate

# Create the vault password file that protects the vault itself
echo "MyUltraS3cureAnsibl3VaultP@ss" > .ansible_vault_password
chmod 600 .ansible_vault_password

# Create the encrypted vault file to hold the GPG passphrase
mkdir -p group_vars/all
ansible-vault create group_vars/all/vault.yml
```

An editor will open. Enter the following content (this is your single GPG passphrase):

```yaml
app_gpg_passphrase: "MyV3ryStr0ngGPGPassphr@s3"
```

Save and close the file.  The GPG passphrase is now securely stored inside the vault.

### 3.2. Install the add-secret.sh Administrative Script

> If you ran `./setup.sh`, `/opt/ansible_secrets/add-secret.sh` is installed automatically from the repository and you can skip the manual installation below.



This helper script automates the creation of new encrypted secrets by securely  
retrieving the GPG passphrase from the Ansible Vault you just created.  

- Create the file `/opt/ansible_secrets/add-secret.sh` and add the source code below.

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

- Make the script executable and set the correct ownership for an administrator.

```bash
sudo chown '<admin_user>:<admin_group>' /opt/ansible_secrets/add-secret.sh
sudo chmod 750 /opt/ansible_secrets/add-secret.sh
```

### 3.3. Create Encrypted Secrets Using the Helper Script

Now, with the vault and helper script in place, you can securely create an encrypted file for each of your application secrets.

```bash
# Ensure you are in the project root and the venv is active
cd /opt/ansible_secrets
source venv/bin/activate

# Create the subdirectory for the GPG files if it doesn't exist
mkdir -p files

# Now, use the helper script to create each secret.
# The script will prompt you for the secret value securely.
# NOTE: the values below are examples only.

echo "Creating Service Alpha secret..."
./add-secret.sh svc_alpha
# --> Enter 'P1aceh0lderAplhaP@ss!' when prompted

echo "Creating Service Beta secret..."
./add-secret.sh svc_beta
# --> Enter 'P1aceh0lderBetaP@ss!' when prompted

echo "Creating Database Gamma secret..."
./add-secret.sh db_gamma
# --> Enter 'P1aceh0lderGammaP@ss!' when prompted

# Deactivate the environment when finished creating secrets
deactivate
```

"After running these commands, verify that your encrypted files (e.g., `svc_alpha_secret.txt.gpg`) have been created in the `/opt/ansible_secrets/files/` directory."

## Section 4: Deployment

4.1. Run the Ansible Playbook

```bash
# Ensure you are in the project root and your venv is active
cd /opt/ansible_secrets
source venv/bin/activate

# Run the playbook
ansible-playbook deploy_secrets.yml
```

### 4.2. Verify the Deployment

After the playbook runs successfully, check the deployed secrets directory.

``` bash
sudo ls -lA /opt/credential_store/
```

The output should look like this (owner, group, permissions, and files must match):

```bash
total 12
-r--r----- 1 service_account appsecretaccess  111 Jul 18 19:30 .gpg_passphrase
-r--r----- 1 service_account appsecretaccess 1408 Jul 18 19:30 db_gamma_secret.txt.gpg
-r--r----- 1 service_account appsecretaccess 1408 Jul 18 19:30 svc_alpha_secret.txt.gpg
-r--r----- 1 service_account appsecretaccess 1408 Jul 18 19:30 svc_beta_secret.txt.gpg
```

## Section 5: Script Integration and Runtime Operation

This section details how your application scripts can securely access secrets at runtime. The project provides reusable helper scripts for both Bash and Python.

### 5.1. Reusable Bash Script (get_secret.sh)

> If you ran `./setup.sh`, this script is installed automatically at `/usr/local/bin/get_secret.sh` with owner `service_account:appsecretaccess` and mode `0750`.



For Bash scripts, the get_secret.sh utility is the standard method for retrieving any secret. It takes a single argument—the name of the secret—and prints its value to standard output.

**Installation:**

- Create the file /usr/local/bin/get_secret.sh.
- Add the following source code to the file:
  
  ```bash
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
  ```

- Set its ownership and permissions:

```bash
sudo chown service_account:appsecretaccess /usr/local/bin/get_secret.sh
sudo chmod 0750 /usr/local/bin/get_secret.sh
```

## 5.2. Reusable Python Modules

> If you ran `./setup.sh`, the Python helper modules are installed automatically under `/usr/local/lib/ansible_secret_helpers/` with owner `service_account:appsecretaccess`, directory mode `0750`, and file mode `0640`.



For Python applications, a two-layer helper system is provided. Applications can use the low-level get_secret() function for direct access to any secret, but the high-level connection_helpers module is the recommended approach for database and LDAP connections.

### Layer 1: Foundational get_secret() Function

The get_secret() function, contained in the secret_retriever.py module, is the core component for fetching any secret's value as a string.

**Installation:**

Create the file /usr/local/lib/ansible_secret_helpers/secret_retriever.py.
Add the following source code:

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

### Layer 2: Recommended `connection_helpers.py` Module

This high-level module provides pre-built functions like `create_db_connection()`, `create_ldap_connection()`, and `create_ntlm_connection()`. It uses `secret_retriever.py` internally, enables TLS certificate verification by default (with optional `ca_certs_file` / `validate_cert` / `use_ssl` parameters), uses `sqlalchemy.engine.URL.create()` for safe credential escaping, and raises exceptions on failure so callers can handle errors cleanly.

**Installation:**

Create the file `/usr/local/lib/ansible_secret_helpers/connection_helpers.py`.
Add the following source code:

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

Set Permissions for All Python Helpers:
Run these commands once to set up the directory and secure both Python helper modules.

```bash
sudo mkdir -p /usr/local/lib/ansible_secret_helpers
sudo chown service_account:appsecretaccess /usr/local/lib/ansible_secret_helpers/*.py
sudo chmod 0640 /usr/local/lib/ansible_secret_helpers/*.py
```


## Section 6: App script ownership and permissions

This is the recommended ownership and permission model for production Python and bash scripts:

- Owner: `service_account`
- Group: `appsecretaccess`
- Permissions: `0750 (-rwxr-x---)`

Here are the ownership and permission mode commands for scripts used with Ansible Secrets. The script in this example is `getemplid.sh`, however, the commands below apply to Python scripts as well.

```bash
sudo chown service_account:appsecretaccess getemplid.sh
sudo chmod 0750 getemplid.sh
```

See the `UTILITIES.md` guide for the `secure-app.sh` script to automate this task.

## Examples

See `examples/EXAMPLES.md` and `examples/load_github_identity.sh` for practical usage patterns (Bash and Python).
