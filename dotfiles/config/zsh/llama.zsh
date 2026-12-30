# Local llama.cpp router helpers (sourced by ~/.zshrc).
# Start llama-server in the foreground with `llamaup` and stop it with Ctrl+C
# or `llamadown` from another terminal.

llamaup() {
  local host="${LLAMA_HOST:-127.0.0.1}"
  local port="${LLAMA_PORT:-8080}"
  local config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
  local presets="${LLAMA_PRESETS:-}"
  local models_max="${LLAMA_MODELS_MAX:-1}"
  local sleep_idle="${LLAMA_SLEEP_IDLE_SECONDS:-600}"

  if [[ -z "$presets" ]]; then
    if [[ -f "$config_home/llama-server/models.ini" ]]; then
      presets="$config_home/llama-server/models.ini"
    elif [[ -f "$config_home/llama.cpp/presets.ini" ]]; then
      presets="$config_home/llama.cpp/presets.ini"
    fi
  fi

  if ! command -v llama-server >/dev/null 2>&1; then
    echo "llama-server not found on PATH" >&2
    return 1
  fi

  if command -v lsof >/dev/null 2>&1 \
    && lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "A process is already listening on ${host}:${port} (use llamadown to stop llama-server)" >&2
    return 1
  elif command -v ss >/dev/null 2>&1 \
    && ss -H -ltn "sport = :${port}" 2>/dev/null | grep -q .; then
    echo "A process is already listening on ${host}:${port} (use llamadown to stop llama-server)" >&2
    return 1
  fi

  local -a args=(
    --host "$host"
    --port "$port"
    --models-max "$models_max"
    --sleep-idle-seconds "$sleep_idle"
  )

  if [[ -n "$presets" && -f "$presets" ]]; then
    args+=(--models-preset "$presets")
  fi

  echo "Starting llama-server router on http://${host}:${port} (sleep idle: ${sleep_idle}s, Ctrl+C or llamadown to stop)"
  llama-server "${args[@]}" "$@"
}

llamadown() {
  local port="${LLAMA_PORT:-8080}"
  local -a pids=()
  local pid comm

  if command -v lsof >/dev/null 2>&1; then
    while IFS= read -r pid; do
      [[ -z "$pid" ]] && continue
      comm="$(ps -o comm= -p "$pid" 2>/dev/null || true)"
      if [[ "${comm##*/}" == "llama-server" ]]; then
        pids+=("$pid")
      fi
    done < <(lsof -nP -iTCP:"$port" -sTCP:LISTEN -t 2>/dev/null)
  else
    while IFS= read -r pid; do
      [[ -z "$pid" ]] && continue
      pids+=("$pid")
    done < <(pgrep -f "llama-server.*--port[= ]${port}" 2>/dev/null)
  fi

  if ((${#pids[@]} == 0)); then
    echo "llama-server is not running on port ${port}"
    return 0
  fi

  kill -TERM "${pids[@]}" 2>/dev/null || true

  local i alive
  for ((i = 0; i < 50; i++)); do
    alive=0
    for pid in "${pids[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        alive=1
        break
      fi
    done
    ((alive == 0)) && break
    sleep 0.1
  done

  for pid in "${pids[@]}"; do
    if kill -0 "$pid" 2>/dev/null; then
      echo "llama-server (PID ${pid}) did not exit cleanly; try: kill -9 ${pid}" >&2
      return 1
    fi
  done

  echo "Stopped llama-server on port ${port} (PID: ${pids[*]})"
}
