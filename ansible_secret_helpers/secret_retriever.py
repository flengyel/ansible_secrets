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

