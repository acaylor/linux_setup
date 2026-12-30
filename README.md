# linux_setup
Scripts and configs for a GNU/Linux system

## Workstation bootstrap

One bootstrap and one mise manifest configure macOS, Ubuntu, and Fedora:

```bash
./workstation-bootstrap.sh
```

Use the work-specific manifest on managed workstations:

```bash
./workstation-bootstrap.sh --work
```

The older `mac-packages.sh` and `ubuntu-dev-bootstrap.sh` names remain as
compatibility wrappers.

### Fedora

On Fedora, run the Fedora entry point instead. It sets up the host pieces that
need root and that mise cannot own, then runs `workstation-bootstrap.sh` with
the same arguments:

```bash
./fedora-dev-bootstrap.sh          # or: ./fedora-dev-bootstrap.sh --work
```

- RPM Fusion free and nonfree, and Steam (x86_64 only; RPM Fusion builds it
  for no other architecture).
- On hosts with a Turing or newer NVIDIA GPU: the `akmod-nvidia` driver with
  CUDA libraries, and the NVIDIA Container Toolkit with its CDI refresh units,
  so Podman can use the GPU (`podman run --device nvidia.com/gpu=all ...`).
  With Secure Boot on, the script creates the akmods signing key and queues it
  for MOK enrollment; reboot once, choose "Enroll MOK", and enter the one-time
  password you set. If the running kernel's `kernel-devel` is unavailable, the
  module is built at the next boot instead.
- Older NVIDIA GPUs are left alone: the current driver supports Turing and
  newer only. Maxwell and Pascal need RPM Fusion's `580xx` legacy branch,
  installed by hand as described in its
  [NVIDIA howto](https://rpmfusion.org/Howto/NVIDIA).

Every step is safe to rerun. `--help` changes nothing, and `--dry-run` prints
the Fedora steps instead of running them before passing the flag on to
`workstation-bootstrap.sh`.

### Fonts

The Ghostty and Zed configs use the DejaVuSansM and SauceCodePro Nerd Fonts.
On macOS they are Homebrew casks in the manifest. Ubuntu and Fedora do not
package Nerd Fonts, so on Linux `workstation-bootstrap.sh` runs
`nerd-fonts.sh`, which installs them per user into
`~/.local/share/fonts/NerdFonts/` from the official ryanoasis/nerd-fonts
release at a pinned version, checked against the release's SHA-256 sums. It
skips fonts already at that version and is skipped by a partial bootstrap
(`--only` or `--skip`). To run it on its own:

```bash
./nerd-fonts.sh            # or --dry-run
fc-list : family | grep -E 'DejaVuSansM Nerd Font Mono|SauceCodePro Nerd Font Mono'
```

### Git and rex

Run these after the bootstrap (and after `zsh-setup.sh`, if you use it). Each
is safe to rerun.

```bash
gh auth login && tea login add   # credentials first: the helpers depend on them
./git-config.sh                  # identity, delta, Git LFS, credential helpers
./debian-setup-rex.sh            # Ubuntu and Debian: rex from its apt repo
./fedora-setup-rex.sh            # Fedora: rex from its dnf repo
```

- `git-config.sh` sets delta as the pager, installs the Git LFS filters, and
  routes credentials for GitHub through `gh` and for every Gitea server listed
  by `tea login list` through `tea`. The Gitea hosts come from tea, so no
  private hostname is stored here.

### Profiling tools for non-workstation hosts

A GPU inference box or other server does not need the whole workstation
bootstrap. `ubuntu-profiling-tools.sh` installs only what benchmarking needs
(`build-essential`, `fio`, `smartmontools`, `nvme-cli`, `lm-sensors`,
`dmidecode`, `numactl`, `pciutils`), and with `--cuda` also Ubuntu's
`nvidia-cuda-toolkit` and `cmake` for GPU tests and other CUDA builds.
CUDA is installed without recommended packages, so the NVIDIA driver is left
alone. It installs only what is missing, so a rerun asks for no password, and
`--dry-run` changes nothing.

To run it on a host that does not have this repository, copy it over and run it
with a terminal for the sudo prompt. Piping the script into `ssh` does not work
here, because its text and the password would share the same terminal input:

```bash
scp ubuntu-profiling-tools.sh HOST: && ssh -t HOST './ubuntu-profiling-tools.sh --cuda'
```

### llama.cpp on a Linux GPU host

`ubuntu-llama-cpp.sh` installs a prebuilt llama.cpp release for x86_64 Linux in
your home directory. It needs no root, no compiler and no CUDA toolkit, only the
NVIDIA driver, because upstream ships Ubuntu CUDA builds with every release and
the CUDA runtime libraries in a second archive that the script unpacks beside
it.

```bash
./ubuntu-llama-cpp.sh                       # newest release that is at least 24 hours old, CUDA 12.8
./ubuntu-llama-cpp.sh --tag b13053          # a specific release
./ubuntu-llama-cpp.sh --backend vulkan      # or: cuda-13.5, cpu
./ubuntu-llama-cpp.sh --dry-run             # resolve and print, download nothing
```

Each archive is checked against the SHA-256 that GitHub publishes for it, and
nothing is installed on a mismatch. The default skips releases newer than 24
hours, the same cooldown the mise config applies to llama.cpp on the Mac, so
the Mac and the GPU host land on comparable builds. Releases install side by
side in `~/.local/opt/llama.cpp/<tag>-<backend>/`; `current` points at the
active one and `~/.local/bin` gets links to `llama-server`, `llama-cli`,
`llama-bench`, `llama-quantize`, `llama-gguf-split` and `llama-perplexity`.
Rolling back is `ln -sfn ~/.local/opt/llama.cpp/<old-release> ~/.local/opt/llama.cpp/current`.
Each CUDA release is about 1.1 GB, and old ones stay until you delete their
directories.

`cuda-13.5` needs a driver that supports CUDA 13.5; `nvidia-smi` shows the
highest CUDA version the installed driver supports, so check it before using
that backend. Copy the script over with `scp` to use it on a host without this
repository.

### Building llama.cpp from source (macOS and Linux)

When you want a native source build (Apple Silicon Metal on macOS, or CUDA,
HIP, Vulkan, or CPU on Linux), `update-llama-cpp.sh` clones or fast-forwards
`ggml-org/llama.cpp`, builds `llama-server` with `-DLLAMA_OPENSSL=ON` and
`-DGGML_NATIVE=ON`, and symlinks `~/.local/bin/llama-server` to the build
output. `workstation-bootstrap.sh` installs it to
`~/.local/bin/update-llama-cpp.sh`, and both mise manifests track `cmake` and
the OpenSSL development headers (`brew:openssl@3`, `apt:libssl-dev`,
`dnf:openssl-devel`).

```bash
update-llama-cpp.sh                         # build latest master (auto-detects GPU backend)
update-llama-cpp.sh b13792                  # pin a specific tag or commit
LLAMA_CPP_BACKEND=vulkan update-llama-cpp.sh
```

#### Running llama-server on demand

On macOS (or any interactive Zsh terminal on Linux),
[`llama.zsh`](dotfiles/config/zsh/llama.zsh) provides `llamaup` and `llamadown`
to run `llama-server` in foreground router mode on `127.0.0.1:8080` with
`--models-max 1` and `--sleep-idle-seconds 600`. It loads
`~/.config/llama-server/models.ini` when present (falling back to
`~/.config/llama.cpp/presets.ini`, or `$LLAMA_PRESETS`).

On a Linux workstation whose GPU also does other work, you can also run
`llama-server` as a systemd user unit only while you want a local model.
[`llama-server.service`](dotfiles/config/systemd/user/llama-server.service) is a
systemd user unit that runs `llama-server` in router mode on
`127.0.0.1:8080`. It loads the model each request names and keeps one model
loaded at a time. The unit has no `[Install]` section, so it cannot be enabled:
nothing starts at login, holds VRAM or blocks idle suspend.

```bash
install -Dm644 dotfiles/config/systemd/user/llama-server.service ~/.config/systemd/user/llama-server.service
install -Dm644 dotfiles/config/llama-server/models.ini.example ~/.config/llama-server/models.ini
systemctl --user daemon-reload
"${EDITOR:-vi}" ~/.config/llama-server/models.ini   # one [section] per model
```

[`models.ini.example`](dotfiles/config/llama-server/models.ini.example) shows
the format. Each section is a model, and its name is what clients send as
`"model"`. Keys are `llama-server` flags without the dashes, or their
`LLAMA_ARG_*` names. Your real `models.ini` stays outside this repository.

```bash
systemctl --user start llama-server     # the router alone uses no VRAM
curl -s 127.0.0.1:8080/v1/models        # the models in models.ini
curl -s 127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model": "example-dense", "messages": [{"role": "user", "content": "hi"}]}'
curl -s 127.0.0.1:8080/models/unload -H 'Content-Type: application/json' \
  -d '{"model": "example-dense"}'      # free the VRAM, keep the server up
systemctl --user stop llama-server      # stop everything and free the GPU
journalctl --user -u llama-server -f    # logs
```

The first request for a model loads it, and a request for another model swaps
it in. To change the flags in the unit (port, `--models-max`, or
`--no-models-autoload` to load only through `POST /models/load`), use
`systemctl --user edit llama-server` rather than editing the installed file.
After editing `models.ini`, restart the unit.

### Zsh

Zsh is configured the same way everywhere with Antidote, as an opt-in step
after the bootstrap:

```bash
./zsh-setup.sh
```

It installs [`dotfiles/zshrc`](dotfiles/zshrc) as `~/.zshrc` and
[`dotfiles/zsh_plugins.txt`](dotfiles/zsh_plugins.txt) as
`~/.zsh_plugins.txt`, backing up a differing file first, then clones Antidote
and makes zsh the login shell. Put machine-specific settings and credentials in
`~/.zshrc.local`, which the managed `~/.zshrc` sources. The Powerlevel10k
prompt config stays per machine: run `p10k configure` where `~/.p10k.zsh` is
missing.

The ownership boundary is deliberate:

- **Native host packages** provide the OS, kernel, GPU drivers, desktop,
  services, shared libraries, compilers, GUI applications, and bootstrap
  utilities. mise's bootstrap package layer selects apt, dnf, or brew entries
  from the same manifest. Tools that read hardware state (btop, nvtop,
  lm-sensors, smartmontools, nvme-cli) are native packages, not mise tools.
- **mise** provides user-scoped runtimes and developer CLIs. Its canonical
  inventory is
  [`mise/workstation.toml`](mise/workstation.toml), which the bootstrap installs
  as `$XDG_CONFIG_HOME/mise/config.toml` (`~/.config/mise/config.toml` by
  default) before running `mise bootstrap`.

Update user tools with `mise outdated` and `mise upgrade`; do not use direct
`npm install -g`, `go install`, `cargo install`, or `pipx install` for tools
listed in the manifest. The bootstrap script backs up a differing existing
mise configuration before replacing it. Portable Zsh fragments under
`dotfiles/config/zsh/` are installed into `$XDG_CONFIG_HOME/zsh/` without
replacing a machine's complete `~/.zshrc`; a small marked block appended to
`~/.zshrc` sources them, so the fragments are active on fresh hosts that never
install this repository's `dotfiles/zshrc`. It also updates mise itself and adds
mise's shims to `~/.zshenv` and `~/.zprofile`, so managed commands retain
precedence in interactive, login, and noninteractive SSH shells. The same PATH
export is prepended to `~/.bash_profile` and `~/.bashrc`, because mise's own
`~/.bash_profile` activation block stops Bash login shells from reading
`~/.profile` and would otherwise leave `mise` itself off PATH.

On the existing Mac, migrate in phases so current Homebrew casks and services
are not taken over prematurely:

```bash
./workstation-bootstrap.sh --only repos,mise-shell-activate,tools
```

After the old `homebrew.mxcl.*` jobs and cask receipts have been migrated, a
plain `./workstation-bootstrap.sh` converges the complete workstation.
`rjyo/moshi/moshi-hook` remains a documented manual macOS exception: its
Homebrew lifecycle metadata is not currently supported by mise's direct
package backend. Blender is managed under mise's `[tools]`. Everything else
the previous `mac-packages.sh` installed has a manifest entry except the retired
`python@3.10` runtime and Gemini CLI.
Casks needed on only one Mac, such as `steam` or `protonvpn`, belong in that
machine's `config.local.toml` rather than the shared manifest:

```toml
[bootstrap.packages]
"brew-cask:steam" = { os = "macos" }
```

Python stays on the 3.14 series, allowing patch upgrades while avoiding the
local 3.15 build's missing standard-library extensions. Python 3.10 is no
longer requested by the shared manifest; existing installations can be kept
until older projects and virtual environments have been checked.
Ubuntu also installs `libgraphviz-dev` alongside Graphviz for applications
that compile against its headers.

When changing Python's minor version on an existing machine, rebuild the
configured Python CLI environments before pruning the old interpreter:

```bash
mise install --force pipx:asciinema pipx:glances pipx:posting
mise upgrade --global
mise prune --dry-run
mise prune --tools
```

Verify the applications run after rebuilding; selecting a new global Python
does not convert existing virtual environments. Project environments and
Python runtimes bundled with native applications have their own lifecycle.

### File browsing, HTTP, and DNS tools

The workstation manifest uses Yazi in place of ranger, xh and Posting in place
of HTTPie, and doggo in place of dog. Run `y` to browse files and change the
shell directory when Yazi exits; `yazi` leaves the shell directory unchanged.
Use `xh` for HTTP requests, `xhs` to default to HTTPS, `posting` for the API
client TUI, and `doggo` for DNS queries.

After bootstrapping an existing machine and verifying the replacements, remove
any remaining old installations and start a new shell to load the `y` helper:

```bash
mise uninstall --all pipx:ranger-fm pipx:httpie aqua:ogham/dog
exec zsh
```

### Sync an existing mise configuration

Fetch upstream and compare the appropriate manifest with the live config
before bootstrapping. Check Git history for intentional removals so stale
local entries are not accidentally restored. Work-only applications such as
Orca belong in `mise/work.toml`.

```bash
git fetch origin
git diff HEAD origin/master -- mise/ workstation-bootstrap.sh
diff -u mise/workstation.toml "${XDG_CONFIG_HOME:-$HOME/.config}/mise/config.toml"
MISE_GLOBAL_CONFIG_FILE="$PWD/mise/workstation.toml" mise --cd /tmp install --dry-run
```

Use `mise/work.toml` in both comparisons and the preview on work machines. The
preview runs outside the home directory so the live home config is not also
discovered as a project config.
Keep machine-only settings in `~/.config/mise/config.local.toml` (under
`$XDG_CONFIG_HOME` when set); mise loads them alongside the shared config and
the bootstrap leaves that file in place.
Preview with mise directly: `workstation-bootstrap.sh --dry-run` still updates
mise and copies configs and shell fragments before mise sees that flag. Review
and back up local edits before applying the manifest. Removing a tool from the
config does not mean its installed versions should be pruned; keep old versions
until projects have been checked.

### Clear rebuildable build caches

`clean-build-caches.py` frees the space that dependency and build caches take
in a source tree (`~/sourcecode` by default), for example before a backup or a
move to another host. It is a dry run unless given `--apply`; `--list` prints
every directory.

```sh
./clean-build-caches.py --list            # what would go, and what is kept and why
./clean-build-caches.py --apply
```

A directory goes only when what stays behind rebuilds it: `node_modules` and
framework output next to `package.json`, `target` next to `Cargo.toml` or
`pom.xml`, a virtualenv next to a requirements file or `pyproject.toml`, and
Python tool caches. Generic names (`build`, `dist`, `bin`, `vendor`, `.cache`)
go only inside a git repository, when git ignores them and a build manifest
sits next to them. Under `.terraform` only `providers/` and `modules/` go, so
run `terraform init` before the next plan. Nothing is removed that holds a
tracked file, a nested repository, Terraform state or tfvars.

There are also some that can work on macOS.

### How to add color to outputs:

With `echo -e` you can use escape characters:

```bash
echo "TEXT COLOR"
echo -e "\e[1;31m RED \e[0m"
echo -e "\e[1;32m GREEN \e[0m"
echo -e "\e[1;33m YELLOW \e[0m"
echo -e "\e[1;34m BLUE \e[0m"
echo -e "\e[1;35m MAGENTA \e[0m"
echo -e "\e[1;36m CYAN \e[0m"
echo ""
echo "BACKGROUND COLOR"
echo -e "\e[1;41m RED \e[0m"
echo -e "\e[1;42m GREEN \e[0m"
echo -e "\e[1;43m YELLOW \e[0m"
echo -e "\e[1;44m BLUE \e[0m"
echo -e "\e[1;45m MAGENTA \e[0m"
echo -e "\e[1;46m CYAN \e[0m"
```
