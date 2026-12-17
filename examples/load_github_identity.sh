#!/bin/bash
#
# load_github_identity.sh - Application script using Ansible Secrets
# to load a GitHub SSH key into the ssh-agent efficiently.
#
# This version persists agent information to ~/.ssh/agent.env to allow
# multiple shell sessions to share a single agent process.

# --- PREAMBLE FOR SCRIPTS ---
set -euo pipefail

# --- Configuration ---
HELPER_SCRIPT="/usr/local/bin/get_secret.sh"
AGENT_ENV="${HOME}/.ssh/agent.env"
SSH_ASKPASS_SCRIPT=""

# --- Functions ---

cleanup() {
  if [[ -n "${SSH_ASKPASS_SCRIPT:-}" ]]; then
    rm -f "${SSH_ASKPASS_SCRIPT}"
  fi
  unset GIT_PASSPHRASE GIT_KEYFILE SSH_KEY_PATH
}

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 131' QUIT
trap 'exit 143' TERM

# --- SSH Agent Management ---

# 1. Try to load existing agent environment.
if [[ -r "${AGENT_ENV}" ]]; then
  source "${AGENT_ENV}" >/dev/null
fi

# 2. Check if the agent is actually reachable.
# ssh-add -l exits 0 (keys loaded), 1 (agent alive, no keys), or 2 (unreachable).
agent_rc=0
if [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
  ssh-add -l >/dev/null 2>&1 || agent_rc=$?
else
  agent_rc=2
fi

if [[ "${agent_rc}" -eq 2 ]]; then
  # If the socket is dead or missing, kill any orphaned agent owned by this user
  # and start a fresh one in sync with agent.env.
  if pgrep -u "${USER}" ssh-agent >/dev/null 2>&1; then
    pkill -u "${USER}" ssh-agent || true
  fi

  mkdir -p "${HOME}/.ssh"
  chmod 700 "${HOME}/.ssh"

  old_umask="$(umask)"
  umask 077
  ssh-agent -s > "${AGENT_ENV}"
  chmod 600 "${AGENT_ENV}"
  umask "${old_umask}"

  source "${AGENT_ENV}" >/dev/null
fi

# --- Retrieval ---

GIT_KEYFILE="$("${HELPER_SCRIPT}" gitkey)"

if [[ -z "${GIT_KEYFILE}" ]]; then
  echo "[ERROR] Failed to retrieve GitHub SSH key file." >&2
  exit 1
fi

SSH_KEY_PATH="${HOME}/.ssh/${GIT_KEYFILE}"

if [[ ! -r "${SSH_KEY_PATH}" ]]; then
  echo "[ERROR] GitHub SSH key file not found or not readable: ${SSH_KEY_PATH}" >&2
  exit 1
fi

# 3. Check if the specific identity is already loaded.
fingerprint="$(ssh-keygen -lf "${SSH_KEY_PATH}" | awk '{print $2}')"
loaded_keys="$(ssh-add -l 2>/dev/null || true)"
if [[ "${loaded_keys}" == *"${fingerprint}"* ]]; then
  # Identity is already loaded; no further action needed.
  exit 0
fi

# If we reached here, the key is not in the agent.
GIT_PASSPHRASE="$("${HELPER_SCRIPT}" gitphrase)"

if [[ -z "${GIT_PASSPHRASE}" ]]; then
  echo "[ERROR] Failed to retrieve GitHub passphrase." >&2
  exit 1
fi

# --- Identity Loading ---

# Load the key using a temporary SSH_ASKPASS helper that reads the passphrase
# from the environment rather than writing it to disk.
old_umask="$(umask)"
umask 077
SSH_ASKPASS_SCRIPT="$(mktemp)"
cat <<'EOF' > "${SSH_ASKPASS_SCRIPT}"
#!/bin/bash
printf '%s\n' "${GIT_PASSPHRASE:-}"
EOF
chmod 700 "${SSH_ASKPASS_SCRIPT}"
umask "${old_umask}"

# Scope GIT_PASSPHRASE and SSH_ASKPASS variables strictly to ssh-add.
# Setting both SSH_ASKPASS_REQUIRE=force (OpenSSH 8.4+) and DISPLAY=":0" with
# '< /dev/null' ensures askpass works across OpenSSH versions.
GIT_PASSPHRASE="${GIT_PASSPHRASE}" \
  DISPLAY=":0" \
  SSH_ASKPASS="${SSH_ASKPASS_SCRIPT}" \
  SSH_ASKPASS_REQUIRE="force" \
  ssh-add "${SSH_KEY_PATH}" < /dev/null

echo "[SUCCESS] GitHub identity loaded into ssh-agent (PID: ${SSH_AGENT_PID:-unknown})."

