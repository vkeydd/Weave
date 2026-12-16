# weave

A tiny, self-contained package weaver for release binaries and repository scripts, written in [Elvish](https://www.google.com/search?q=https%3A%2F%2Felv.sh%2F).

`weave` installs tools from GitHub, GitLab, and Codeberg into a versioned local store and exposes them via symlinks in your `PATH`, giving you declarative manifests, dry-run updates, and instant rollbacks without external runtime complexity.

## Features

- **Multi-forge support:** Fetch from `github:owner/repo`, `gitlab:group/repo`, `codeberg:owner/repo`, full HTTPS URLs, or shorthand `owner/repo` (defaults to GitHub).
- **Release assets & archives:** Automatically filters out checksums, signatures, and non-Linux packages (`.deb`, `.rpm`, macOS, Windows), selects the matching architecture (`x86_64`, `aarch64`, `armv7l`, `i686`), and unpacks `.tar.*`, `.tgz`, `.txz`, `.tbz2`, `.zip`, `.gz`, or standalone binaries.
- **Repository scripts:** Track individual scripts (`.sh`, `.bash`, `.elv`, or any executable with a shebang/interpreter) directly from a branch, tag, or commit. Script versions are tracked using the first 12 characters of their SHA-256 digest.
- **Versioned store & instant rollback:** Keeps the last `WEAVE_KEEP` (default `3`) versions in `$WEAVE_HOME/store/<name>/<version>/` and links the active binary into `$WEAVE_BIN` (default `~/.local/bin`). Rolling back only updates a symlink.
- **Imperative or declarative:** Manage packages ad-hoc from the CLI (`weave add`, `weave update`), or declare everything in `~/.config/weave/weave.toml` and run `weave sync`.

## Requirements

- `elvish` >= 0.21
- `curl`
- `tar`
- `sha256sum`
- `find`
- `unzip` (required only for `.zip` release archives)
- `yq` (optional, required only if using YAML manifests instead of TOML)

## Installation

### One-Line Installer

Using `curl`:

```sh
curl -fsSL https://raw.githubusercontent.com/vkeydd/Weave/main/installer.sh | sh
```

Using `wget`:

```sh
wget -qO- https://raw.githubusercontent.com/vkeydd/Weave/main/installer.sh | sh
```

To install to a custom prefix (for example `/usr/local`):

```sh
curl -fsSL https://raw.githubusercontent.com/vkeydd/Weave/main/install.sh | PREFIX=/usr/local sh
```

### Using GNU Make

Clone the repository and run:

```sh
make check      # Verify required runtime dependencies
make install    # Install weave to ~/.local/bin/weave
make uninstall  # Remove ~/.local/bin/weave
```

Make sure `~/.local/bin` (or your custom `WEAVE_BIN`) is included in your `PATH`.

## CLI Usage

| Command | Description |
| :--- | :--- |
| `weave add <source> [name] [flags]` | Install a release binary or repository script |
| `weave sync [--prune]` | Install or update all entries defined in the manifest |
| `weave update [-n\|--dry] [name...]` | Update all (or specified) installed packages; `-n` previews changes |
| `weave rollback <name> [version]` | Switch symlink back to a previous kept version |
| `weave list` | Show installed packages, active versions, kept versions, and `held` status |
| `weave remove <name>...` | Remove package symlink, store directory, and state entry (alias: `rm`) |
| `weave help` | Print command usage summary (`-h`, `--help`) |

### `weave add` Flags

| Flag | Description |
| :--- | :--- |
| `--asset=<regex>` | Custom regex to match a specific release asset filename |
| `--bin=<name>` | Executable name to locate inside the unpacked archive |
| `--path=<file>` | Fetch a single file from the repository instead of a release asset |
| `--ref=<ref>` | Branch, tag, or commit for `--path` (defaults to trying `main`, then `master`) |
| `--tag=<tag>` | Pin a specific release tag instead of `latest` |
| `--link=<name>` | Symlink name created in `$WEAVE_BIN` (defaults to package name) |
| `--interpreter=<cmd>` | Interpreter wrapper (`bash`, `python3`, etc.) when a script has no shebang |
| `--force` | Reinstall even if the current version matches |

### CLI Examples

```sh
# Install a release binary (architecture and Linux asset auto-detected)
weave add github:BurntSushi/ripgrep rg --bin=rg

# Install a single script from a repository
weave add github:dylanaraps/neofetch --path=neofetch --ref=master

# Install from Codeberg
weave add codeberg:user/tools mytool --path=scripts/mytool.sh --ref=main

# Preview available updates without downloading
weave update -n

# Roll back to the previous kept version
weave rollback ripgrep
```

## Declarative Manifest (`weave.toml`)

Manifests are optional. When running `weave sync`, `weave` checks for a manifest in the following order:

1. `$WEAVE_MANIFEST`
2. `$WEAVE_CONFIG/weave.toml`
3. `$WEAVE_CONFIG/weave.yaml`
4. `$WEAVE_CONFIG/weave.yml`

TOML is recommended because `weave.elv` includes a built-in TOML parser with zero extra dependencies. YAML manifests require `yq` in `PATH`.

### Manifest Keys

| Key | Required | Description |
| :--- | :--- | :--- |
| `source` | Yes | Repository source (`github:owner/repo`, `gitlab:group/repo`, `codeberg:owner/repo`, or URL) |
| `bin` | No | Executable name inside the archive (defaults to section name) |
| `link` | No | Symlink name in `$WEAVE_BIN` (defaults to section name) |
| `asset` | No | Regex to match the release asset filename |
| `tag` | No | Pin a specific release tag |
| `path` | No | Repository file path for script-based installs |
| `ref` | No | Branch, tag, or commit used with `path` |
| `interpreter` | No | Explicit interpreter for scripts without a shebang or recognized extension (`.elv`, `.bash`, `.sh`) |

### Example `weave.toml`

```toml
[ripgrep]
source = "github:BurntSushi/ripgrep"
bin    = "rg"

[neovim]
source = "github:neovim/neovim"
asset  = 'nvim-linux-x86_64\.tar\.gz$'
bin    = "nvim"

[fzf]
source = "github:junegunn/fzf"
tag    = "v0.56.3"
bin    = "fzf"

[neofetch]
source = "github:dylanaraps/neofetch"
path   = "neofetch"
ref    = "master"

[bat]
source = "github:sharkdp/bat"
bin    = "bat"
link   = "batcat"
```

Apply the manifest:

```sh
weave sync
```

Remove packages that were previously installed via `weave sync` (`origin = manifest`) and later deleted from the manifest:

```sh
weave sync --prune
```

Packages installed manually via `weave add` (`origin = cli`) are not removed by `weave sync --prune`.

## How Store, State, and Rollbacks Work

### Directory Layout

```text
$WEAVE_HOME/
├── state.json                  # Tracks specs, active version, kept versions, origin, and held flag
├── tmp/                        # Temporary download/unpack directories (cleaned automatically)
└── store/
    └── <package>/
        └── <version>/          # Release tag or 12-char SHA-256 (for scripts)
            └── ...

$WEAVE_BIN/
└── <link> -> $WEAVE_HOME/store/<package>/<version>/<bin>
```

### Rollbacks and `held` State

When you run `weave rollback <name>` without a version, `weave` steps back one position in the package's kept `versions` list and repoints the symlink in `$WEAVE_BIN`.

Rolling back marks the package as `[held]` in `state.json`:
- Running `weave update` skips held packages so they are not silently upgraded again.
- Running `weave update <name>` explicitly clears the hold and updates the package.

## Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `WEAVE_HOME` | `$XDG_DATA_HOME/weave` or `~/.local/share/weave` | Base directory for `store/`, `tmp/`, and `state.json` |
| `WEAVE_BIN` | `~/.local/bin` | Directory where executable symlinks are created |
| `WEAVE_CONFIG` | `$XDG_CONFIG_HOME/weave` or `~/.config/weave` | Directory searched for `weave.toml` / `weave.yaml` / `weave.yml` |
| `WEAVE_MANIFEST` | *(unset)* | Explicit path to a manifest file (overrides `WEAVE_CONFIG` lookup) |
| `WEAVE_KEEP` | `3` | Number of versions to retain per package in `store/` |
| `GITHUB_TOKEN` | *(unset)* | Optional Bearer token for GitHub API rate limits or private repos |
| `GITLAB_TOKEN` | *(unset)* | Optional `PRIVATE-TOKEN` for GitLab API rate limits or private repos |
| `CODEBERG_TOKEN` | *(unset)* | Optional token for Codeberg API rate limits or private repos |


## License

This project licensed under the [Mozilla Public License 2.0](LICENSE) (`MPL-2.0`).
