# Ansible Secrets: Examples and Usage Patterns

This directory contains practical examples for consuming secrets within application projects. These patterns ensure that sensitive data remains encrypted on disk and is only decrypted into memory at runtime by authorized users.

## Architectural Overview

Application scripts operate independently of the Ansible Deployment Project (/opt/ansible_secrets). 
They interact solely with the Runtime Secrets Directory (/opt/credential_store) via system-wide helper scripts.

| **Component** Location | Purpose |
|---|---|
| **Bash Helper** <br>`/usr/local/bin/get_secret.sh` | Decrypts a specific secret to `stdout`. |
| **Python Library** <br>`/usr/local/lib/ansible_secret_helpers` | Provides programmatic secret retrieval. |
| **Credential Store** <br>`/opt/credential_store` | Contains GPG-encrypted secrets and the master passphrase. |


## 1. Bash Example: GitHub Identity Loader

The load_github_identity.sh script is a reference implementation for non-interactively loading an SSH key into the ssh-agent.

This example uses **two secrets**:

- `gitkey`: the **SSH key filename** under `~/.ssh/`. The script derives `SSH_KEY_PATH="$HOME/.ssh/$gitkey"`.
- `gitphrase`: the **SSH key passphrase** used by `ssh-add`.


### Features

- Secret-derived key selection: Retrieves `gitkey` and derives the key path under `~/.ssh/`.

- Idempotency: Checks if the identity is already loaded before attempting decryption.
    
- Process Management: Automatically handles `ssh-agent` lifecycle (only restarting the agent if it is unreachable) and persists environment variables to `~/.ssh/agent.env` with mode `0600`.
    
- Security: Uses `SSH_ASKPASS` (`SSH_ASKPASS_REQUIRE=force`) with a temporary, self-deleting helper script that reads `GIT_PASSPHRASE` from a command-scoped environment variable so the passphrase is never written to disk.
    

### Shell Integration

To automate your workflow, add the following to your `~/.bashrc`:

```bash
# Reuse persisted ssh-agent environment created by load_github_identity.sh.
if [[ -r "${HOME}/.ssh/agent.env" ]]; then
  source "${HOME}/.ssh/agent.env" >/dev/null
fi

# Ensure GitHub SSH identity is loaded after restarts.
if ! ssh-add -l >/dev/null 2>&1 && [[ -x /usr/local/bin/load_github_identity.sh ]]; then
  /usr/local/bin/load_github_identity.sh >/dev/null 2>&1
  if [[ -r "${HOME}/.ssh/agent.env" ]]; then
    source "${HOME}/.ssh/agent.env" >/dev/null
  fi
fi
```

## 2. Python Example: Programmatic Retrieval

Python applications should use the secret_retriever module for direct integration.

### Usage Pattern

```python
import sys

HELPER_LIB_PATH = "/usr/local/lib/ansible_secret_helpers"
if HELPER_LIB_PATH not in sys.path:
    sys.path.append(HELPER_LIB_PATH)

from secret_retriever import get_secret


def main():
    try:
        # Retrieve secret 'gitphrase' (matches gitphrase_secret.txt.gpg)
        git_pass = get_secret("gitphrase")

        # Application logic here...
        # print(f"Successfully retrieved secret of length: {len(git_pass)}")

        # Best Practice: Drop local reference when done
        del git_pass

    except Exception as e:
        print(f"Failed to retrieve secret: {e}", file=sys.stderr)


if __name__ == "__main__":
    main()
```

## 3. Mandatory Security Protocols

To maintain the integrity of the Ansible Secrets system, all application scripts must adhere to the following:

1. Access Control: The executing user must be a member of the `appsecretaccess` group.
    
2. Memory Hygiene:

- Bash: Always use `trap unset SECRET_VAR EXIT` to prevent secrets from lingering in the environment.
    
- Python: Minimize the scope of secret variables and avoid passing them to logging functions.
    
3. No Disk Persistence: Plaintext secrets must never be written to disk, including temporary files or `/dev/shm`.
    
4. Permissions: Production scripts should be owned by `service_account:appsecretaccess` with mode `0750`.
    

## Deployment note for this example

For this example, ensure your `deploy_secrets.yml` deploys:

- `gitkey_secret.txt.gpg`
- `gitphrase_secret.txt.gpg`

These must appear in `encrypted_secret_files`, and the files must exist under `/opt/ansible_secrets/files/` before running the playbook.

## Troubleshooting

- "Permission Denied": Check group membership with groups. Note that group changes require a fresh login session to take effect.
    
- "GPG: decryption failed": Ensure the GPG passphrase file is present at `/opt/credential_store/.gpg_passphrase` and readable by your group.
    

