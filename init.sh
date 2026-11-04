#!/usr/bin/env bash
# AA-SI workstation setup.
#
# Idempotent and safe to re-run, but designed for a first-time user: the
# voice walks you through what's being set up and why, sets expectations
# for how long things take, and ends with a clear "what to try first."
#
# This variant assumes the base image already has Python 3.13 installed
# and creates the venv at ~/venv313.

set -euo pipefail


# ---------------------------------------------------------------------------
# 0. Bootstrap: install `gum` for live spinners and styled output.
# ---------------------------------------------------------------------------

GUM_VERSION="0.14.5"
GUM_DIR="$HOME/.local/bin"
mkdir -p "$GUM_DIR"

PLAIN_MODE=0
if [[ ! -t 1 ]]; then
    PLAIN_MODE=1
elif ! command -v gum >/dev/null 2>&1 && [[ ! -x "$GUM_DIR/gum" ]]; then
    arch=$(uname -m)
    case "$arch" in
        x86_64)  gum_arch="Linux_x86_64" ;;
        aarch64) gum_arch="Linux_arm64" ;;
        *)       gum_arch="" ;;
    esac
    if [[ -n "$gum_arch" ]] \
        && curl -fsSL --connect-timeout 5 \
             "https://github.com/charmbracelet/gum/releases/download/v${GUM_VERSION}/gum_${GUM_VERSION}_${gum_arch}.tar.gz" \
             -o /tmp/gum.tgz 2>/dev/null \
        && tar -xzf /tmp/gum.tgz -C /tmp 2>/dev/null \
        && cp "/tmp/gum_${GUM_VERSION}_${gum_arch}/gum" "$GUM_DIR/gum" 2>/dev/null \
        && chmod +x "$GUM_DIR/gum" 2>/dev/null
    then
        rm -rf "/tmp/gum_${GUM_VERSION}_${gum_arch}" /tmp/gum.tgz
        export PATH="$GUM_DIR:$PATH"
    else
        PLAIN_MODE=1
    fi
fi

if [[ -x "$GUM_DIR/gum" ]] && ! command -v gum >/dev/null 2>&1; then
    export PATH="$GUM_DIR:$PATH"
fi
if ! command -v gum >/dev/null 2>&1; then
    PLAIN_MODE=1
fi


# ---------------------------------------------------------------------------
# Helpers.
# ---------------------------------------------------------------------------

# Generic single-line bordered banner. Kept for any future short-title use.
banner() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '\n=== %s ===\n\n' "$1"
        return
    fi
    gum style \
        --foreground 39 --bold \
        --border rounded --border-foreground 39 \
        --padding "1 4" --margin "1 0" --align center \
        "$1"
}

# Welcome banner — wider, multi-line, width-aware. Replaces the single-line
# emoji-driven version, which had two long-running issues:
#   1) electric-cyan (color 51) is hard to read on light terminals
#   2) the leading 🐟 / trailing 🌊 glyphs render as tofu boxes on terminals
#      without an emoji-capable font (common over plain SSH), making the
#      whole banner look "broken"
# This version uses a more neutral blue (color 39), a double-line border,
# and an ASCII-only title with the project description on a second line.
# It also caps content width so the banner doesn't sprawl on wide terminals
# and degrades to a centered un-bordered title on narrow ones.
banner_welcome() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '\n'
        printf '  ============================================================\n'
        printf '                       AA-SI WORKSTATION\n'
        printf '          NOAA Active Acoustics Strategic Initiative\n'
        printf '  ============================================================\n\n'
        return
    fi

    local term_w content_w
    term_w=$(tput cols 2>/dev/null || echo 80)
    # Cap at 60 cols so the banner stays readable on ultra-wide terminals;
    # shrink to fit on narrow ones, leaving a 6-col margin for the border.
    if (( term_w >= 70 )); then
        content_w=60
    else
        content_w=$(( term_w - 6 ))
    fi
    (( content_w < 36 )) && content_w=36

    if (( term_w >= 50 )); then
        gum style \
            --align center --bold --foreground 39 \
            --border double --border-foreground 39 \
            --padding "1 3" --margin "1 0" \
            --width "$content_w" \
            "AA-SI WORKSTATION SETUP" \
            "" \
            "NOAA Active Acoustics Strategic Initiative"
    else
        # Very narrow terminal — skip the border entirely.
        gum style --align center --bold --foreground 39 --margin "1 0 0 0" \
            "AA-SI WORKSTATION SETUP"
        gum style --align center --foreground 250 --margin "0 0 1 0" \
            "NOAA Active Acoustics Strategic Initiative"
    fi
}

# Multi-line styled paragraph (used for the intro and the closing block).
para() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '%s\n' "$@"
        return
    fi
    gum style --foreground 252 --margin "0 0 0 2" "$@"
}

# A section header. Phrased as a full sentence describing the outcome,
# not the command being run.
section() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '\n--- %s ---\n' "$1"
        return
    fi
    gum style --foreground 99 --bold --margin "1 0 0 0" "▸ $1"
}

# Optional one-line note explaining what's about to happen, or how long.
note() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '   %s\n' "$1"
        return
    fi
    gum style --foreground 245 --italic --margin "0 0 0 4" "$1"
}

info()    { _styled "$1" "245"; }
success() { _styled "✓ $1" "84"; }
warn()    { _styled "! $1" "214"; }
problem() { _styled "✗ $1" "203"; }

_styled() {
    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '  %s\n' "$1"
    else
        gum style --foreground "$2" "  $1"
    fi
}


# ---------------------------------------------------------------------------
# Live spinner with elapsed time + tail of command output.
#
# We draw the spinner ourselves with ANSI escape codes (carriage return +
# clear-to-end-of-line) instead of using `gum spin`, because gum's
# --title.file flag isn't available in all versions and we want a single
# code path that works everywhere gum is present.
# ---------------------------------------------------------------------------

# Cursor + line-control escapes.
ESC_HIDE_CURSOR=$'\e[?25l'
ESC_SHOW_CURSOR=$'\e[?25h'
ESC_CLEAR_LINE=$'\r\e[2K'
ESC_DIM=$'\e[2m'
ESC_CYAN=$'\e[36m'
ESC_RESET=$'\e[0m'

spin_pretty() {
    local label="$1"; shift

    if [[ $PLAIN_MODE -eq 1 ]]; then
        printf '  ... %s\n' "$label"
        "$@"
        return $?
    fi

    local tmpdir
    tmpdir=$(mktemp -d -t aa-spin-XXXXXX)
    local logfile="$tmpdir/log"

    : >"$logfile"

    # Run the wrapped command in the background.
    ( "$@" >"$logfile" 2>&1 ) &
    local cmdpid=$!

    # Make sure we restore the cursor even if the user Ctrl-C's.
    trap 'printf "%s" "$ESC_SHOW_CURSOR"' INT TERM
    printf '%s' "$ESC_HIDE_CURSOR"

    # Spinner frames (Braille dots, the same set gum uses).
    local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    local frame_count=${#frames[@]}

    local start now elapsed mins secs frame_idx=0 line term_w max_tail
    start=$(date +%s)

    while kill -0 "$cmdpid" 2>/dev/null; do
        now=$(date +%s)
        elapsed=$(( now - start ))
        mins=$(( elapsed / 60 ))
        secs=$(( elapsed % 60 ))

        term_w=$(tput cols 2>/dev/null || echo 100)
        # 4 cols spinner glyph + space, label, " (m:ss)  " ~10 cols, then tail.
        max_tail=$(( term_w - ${#label} - 18 ))
        (( max_tail < 20 )) && max_tail=20

        line=""
        if [[ -s "$logfile" ]]; then
            # grep -a: `tail -c` can cut a multi-byte character (pip's
            # progress bar) in half, and grep then calls the input binary and
            # prints "binary file matches" instead of the line.
            line=$(tail -c 4000 "$logfile" 2>/dev/null \
                | tr -d '\r' \
                | grep -a -v '^[[:space:]]*$' 2>/dev/null \
                | tail -n 1 \
                | tr -dc '[:print:][:space:]' \
                | cut -c1-"$max_tail")
        fi

        # Compose: clear-line + cyan spinner + label + dim "(m:ss)" + dim tail.
        # Format must have 12 specifiers to match the 12 args. The previous
        # version had 11 — missing the %s for the ESC_DIM that wraps the
        # (m:ss) time — which made printf try to interpret the ESC_DIM
        # escape sequence as an integer for %d ("printf: : invalid number"),
        # visible whenever $line was non-empty.
        if [[ -n "$line" ]]; then
            printf '%s%s%s%s  %s%s(%d:%02d)%s  %s%s%s' \
                "$ESC_CLEAR_LINE" \
                "$ESC_CYAN" "${frames[$frame_idx]}" "$ESC_RESET" \
                "$label" \
                "$ESC_DIM" "$mins" "$secs" "$ESC_RESET" \
                "$ESC_DIM" "$line" "$ESC_RESET"
        else
            printf '%s%s%s%s  %s%s(%d:%02d)%s' \
                "$ESC_CLEAR_LINE" \
                "$ESC_CYAN" "${frames[$frame_idx]}" "$ESC_RESET" \
                "$label" \
                "$ESC_DIM" "$mins" "$secs" "$ESC_RESET"
        fi

        frame_idx=$(( (frame_idx + 1) % frame_count ))
        sleep 0.1
    done

    # Wait for the command and capture its real exit code.
    wait "$cmdpid"
    local rc=$?

    # Clear the spinner line, restore cursor, untrap.
    printf '%s%s' "$ESC_CLEAR_LINE" "$ESC_SHOW_CURSOR"
    trap - INT TERM

    # Print a final status line so we have a record of what just ran.
    if [[ $rc -eq 0 ]]; then
        success "$label"
    else
        problem "$label didn't complete (exit $rc). Last lines of output:"
        tail -n 30 "$logfile" | sed 's/^/    /' >&2
    fi

    rm -rf "$tmpdir"
    return $rc
}


# ===========================================================================
# Onboarding starts here.
# ===========================================================================

banner_welcome

para \
    "AA-SI is NOAA's Active Acoustics Strategic Initiative — a Python toolkit" \
    "for processing fisheries acoustic data (Sv, TS, MVBS, NASC) from Simrad" \
    "EK60 / EK80 echosounders." \
    "" \
    "This script gets your workstation ready: it installs the AA-SI tools" \
    "and the in-terminal assistant 'aa-help', and mounts the prod data" \
    "bucket read-only. Most of it runs unattended." \
    "" \
    "Total time: about 2–4 minutes on a fresh GCP image, faster on re-run." \
    "If a step looks slow, check the line below the spinner — it shows live" \
    "progress so you'll know nothing is hung."

declare -A RESULTS=()


# ---------------------------------------------------------------------------
# 1. Helm-repo cleanup.
# ---------------------------------------------------------------------------

section "Cleaning up stale package sources"
note "Some GCP base images ship with an old Helm repo that fails to update. We remove it if found."

BAD_REPO="https://baltocdn.com/helm/stable/debian"
FOUND_FILES=$(sudo grep -Rl "$BAD_REPO" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null || true)
if [[ -n "$FOUND_FILES" ]]; then
    while IFS= read -r f; do
        info "removing $f"
        sudo rm -f "$f"
    done <<< "$FOUND_FILES"
    RESULTS[stale-sources]="cleaned"
else
    success "nothing to clean — your sources look fine."
    RESULTS[stale-sources]="already clean"
fi


# ---------------------------------------------------------------------------
# 2. System packages.
# ---------------------------------------------------------------------------

section "Refreshing the system"
note "Updating apt indexes and applying any pending OS package upgrades."

spin_pretty "refreshing package lists" sudo apt-get update -qq
spin_pretty "applying available upgrades" sudo apt-get upgrade -y -qq
RESULTS[system-packages]="up to date"


# ---------------------------------------------------------------------------
# 3. Python 3.13 (image-provided).
#
# This image ships with Python 3.13 already installed, so we just verify
# it's present and usable. If `python3.13` isn't on PATH for some reason,
# we bail loudly rather than silently falling back to a different Python
# — the AA-SI stack is pinned to 3.13 in this script.
# ---------------------------------------------------------------------------

section "Verifying Python 3.13 is available"
note "AA-SI tools target Python 3.13. This image ships with it pre-installed; we just confirm it's usable."

if ! command -v python3.13 >/dev/null 2>&1; then
    problem "python3.13 not found on PATH."
    problem "This script expects an image with Python 3.13 already installed."
    problem "If you're on a different image, install Python 3.13 first or use the build-from-source variant of init.sh."
    exit 1
fi

if ! python3.13 -m ensurepip --version >/dev/null 2>&1; then
    problem "python3.13 was found at $(command -v python3.13) but 'ensurepip' isn't available."
    problem "The system Python 3.13 looks incomplete; install python3.13-venv (Debian/Ubuntu) and re-run."
    exit 1
fi

success "Python 3.13 is ready at $(command -v python3.13) ($(python3.13 --version))."
RESULTS[python]="system (pre-installed)"


# ---------------------------------------------------------------------------
# 4. Virtual environment.
# ---------------------------------------------------------------------------

section "Creating your AA-SI virtual environment"
note "Everything AA-SI installs lives in ~/venv313, isolated from system Python. The venv auto-activates from your shell once setup is done."

if [[ ! -d "$HOME/venv313" ]]; then
    spin_pretty "creating the venv" python3.13 -m venv "$HOME/venv313"
    RESULTS[venv]="created"
else
    success "~/venv313 already exists — reusing it."
    RESULTS[venv]="reused"
fi

# shellcheck disable=SC1091
source "$HOME/venv313/bin/activate"
success "venv active. You're now using $(python --version)."


# ---------------------------------------------------------------------------
# 5. /opt payload (placeholder).
# ---------------------------------------------------------------------------

if [[ -d /opt && -n "$(ls -A /opt 2>/dev/null)" ]]; then
    section "Image-baked payload detected"
    note "Some AA-SI images stage extra files in /opt. None enabled in this script — uncomment the cp lines if your image needs them."
fi


# ---------------------------------------------------------------------------
# 6. Knowledge directory + repo prompt aggregation.
# ---------------------------------------------------------------------------

section "Preparing your knowledge directory"
note "~/aa-docs is where you keep notes, manuals, and other reference material that 'aa-help' will search when you ask it questions."

AA_DOCS_HOME="$HOME/aa-docs"
REPO_PROMPTS_DIR="$AA_DOCS_HOME/repo-prompts"
mkdir -p "$AA_DOCS_HOME" "$REPO_PROMPTS_DIR"
success "knowledge directory ready at $AA_DOCS_HOME"

CLONE_STAGE=$(mktemp -d -t aa-clones-XXXXXX)
trap 'rm -rf "$CLONE_STAGE"' EXIT

aggregate_prompts_from_repo() {
    local repo_url="$1"
    local name="$2"
    local clone_dir="$CLONE_STAGE/$name"
    local dest="$REPO_PROMPTS_DIR/$name"

    if ! spin_pretty "fetching $name's prompt files" \
            git clone --depth 1 "$repo_url" "$clone_dir"; then
        warn "couldn't reach $repo_url — skipping its prompts (you can re-run this script later to retry)."
        RESULTS[prompts-$name]="skipped (network)"
        return 0
    fi

    if [[ -d "$clone_dir/docs/prompts" ]]; then
        rm -rf "$dest"
        mkdir -p "$dest"
        cp -r "$clone_dir/docs/prompts/." "$dest/"
        local count
        count=$(find "$dest" -type f | wc -l)
        success "$name: collected $count prompt file(s)"
        RESULTS[prompts-$name]="$count file(s)"
    else
        info "$name has no prompt directory yet — that's fine."
        RESULTS[prompts-$name]="none yet"
    fi
}


# ---------------------------------------------------------------------------
# 7. Install AA-SI Python packages.
# ---------------------------------------------------------------------------

section "Installing AA-SI tools"
note "These are the actual data-processing libraries. Each install pulls fresh source from GitHub, then we cache the docs into your knowledge directory."

spin_pretty "upgrading pip itself" pip install --upgrade pip
spin_pretty "installing common scientific deps (matplotlib, toml, pyworms)" \
    pip install pyworms matplotlib toml

section "Installing aalibrary"
note "The core data-fetch and processing library. Includes the 'aa-*' command-line tools you'll use every day."
spin_pretty "downloading and installing aalibrary" \
    pip install --no-cache-dir --force-reinstall \
        git+https://github.com/nmfs-ost/AA-SI_aalibrary
RESULTS[pkg-aalibrary]="installed"
aggregate_prompts_from_repo "https://github.com/nmfs-ost/AA-SI_aalibrary" "aalibrary"

section "Installing AA-SI_KMeans"
note "K-means and ML utilities for echo classification."
spin_pretty "downloading and installing AA-SI_KMeans" \
    pip install --no-cache-dir --force-reinstall \
        git+https://github.com/nmfs-ost/AA-SI_KMeans
RESULTS[pkg-echoml]="installed"
aggregate_prompts_from_repo "https://github.com/nmfs-ost/AA-SI_KMeans" "AA-SI_KMeans"


# ---------------------------------------------------------------------------
# 7a. echosms + echoregions.
#
# echosms: standard PyPI install, no surprises.
#
# echoregions: the 0.2.3 wheel on PyPI had two problems in this
# environment: it could ship without `_echoregions_version.py` (so
# `import echoregions` failed), and it pinned `zarr<3`, which pip honoured by
# downgrading zarr and breaking echopype 0.11+ (a zarr-3 API). We used to
# install from the GitHub main branch to get both fixes.
#
# 0.2.4 (2026) is released with both fixed (it requires zarr>=3 and ships
# the version file), so it now comes from PyPI, with GitHub main only if
# PyPI can't be reached. Two things to keep:
#   - Never --force-reinstall it WITH its dependencies. That reinstalls
#     numpy, pandas, xarray, zarr, numcodecs, dask… at whatever is newest,
#     underneath aalibrary's own pins (it moved numcodecs off aalibrary's
#     pinned 0.15.1 on every run).
#   - echoregions has no `__version__`; its version is in its package
#     metadata. Checking `echoregions.__version__` made every good install
#     look broken and sent it down the fallback.
# ---------------------------------------------------------------------------

section "Installing echosms and echoregions"
note "Sister libraries for scattering models (echosms) and Echoview region handling (echoregions)."

spin_pretty "installing echosms (PyPI)" pip install --no-cache-dir echosms
RESULTS[pkg-echosms]="installed"

# These are wrapped in functions so spin_pretty can run them as a single
# command and capture their full output for its tail-of-log display.
_install_echoregions() {
    pip install --no-cache-dir --upgrade "echoregions>=0.2.4" \
        && _restore_echoregions_version_file
}

_install_echoregions_from_git() {
    pip install --no-cache-dir --upgrade \
        "echoregions @ git+https://github.com/OSOceanAcoustics/echoregions.git@main" \
        && _restore_echoregions_version_file
}

_restore_echoregions_version_file() {
    # Earlier versions of this script could overwrite echoregions' own
    # _echoregions_version.py with a stub ("0.0.0+stub"); reinstalling
    # echoregions alone (--no-deps) puts the real one back.
    if python -c "import _echoregions_version as v, sys; sys.exit(0 if 'stub' in str(v.version) else 1)" 2>/dev/null; then
        pip install --no-cache-dir --force-reinstall --no-deps "echoregions>=0.2.4"
    fi
}

_verify_echoregions() {
    python -c "import importlib.metadata as m, echoregions; print('echoregions', m.version('echoregions'))"
}

if spin_pretty "installing echoregions (PyPI)" _install_echoregions \
        && spin_pretty "verifying echoregions import" _verify_echoregions; then
    RESULTS[pkg-echoregions]="installed ($(_verify_echoregions 2>/dev/null | awk '{print $2}'))"
else
    warn "echoregions from PyPI didn't install or import — trying its GitHub main branch."
    if spin_pretty "installing echoregions (GitHub main)" _install_echoregions_from_git \
            && spin_pretty "verifying echoregions import" _verify_echoregions; then
        RESULTS[pkg-echoregions]="installed (GitHub main)"
    else
        problem "echoregions could not be installed or imported. aa-evr will not work until it is."
        RESULTS[pkg-echoregions]="FAILED"
    fi
fi


# ---------------------------------------------------------------------------
# 7b. Pin zarr to >=3.
#
# aalibrary's requirements (src/aalibrary/requirements.txt) allow
# `zarr>=2.14`, so depending on install order pip can settle on a zarr 2,
# which breaks echopype 0.11+ (it imports `zarr.codecs.BloscCodec`, a
# zarr-3 API). Stores the console tools write since zarr 3.1 keep strings
# as `fixed_length_utf32`, which zarr 3.0.x can't read either. So zarr is
# set to 3.1 or newer here, AFTER all the AA-SI packages are installed.
# (aalibrary's old setup.py names `zarr==2.8.3`, but pip doesn't read it:
# the package is built from pyproject.toml and that requirements file.)
# ---------------------------------------------------------------------------

section "Pinning zarr to a working version"
note "echopype needs zarr 3, and the stores the aa-* tools write need zarr 3.1 or newer to read. This makes sure that's what is installed."
spin_pretty "ensuring zarr>=3.1 is installed" \
    pip install --no-cache-dir --upgrade "zarr>=3.1,<4"
RESULTS[zarr-pin]="zarr>=3.1,<4"


# ---------------------------------------------------------------------------
# 7c. Smoke test: verify the whole stack imports cleanly.
# ---------------------------------------------------------------------------

section "Verifying the AA-SI Python stack"
note "Importing every key library in one shot. If this fails, the rest of the script's output will tell you exactly where to look."

_verify_stack() {
    python - <<'PY'
import importlib.metadata
import sys
mods = ["echopype", "echoregions", "zarr", "aalibrary"]
versions = {}
for m in mods:
    mod = __import__(m)
    try:
        versions[m] = importlib.metadata.version(m)
    except importlib.metadata.PackageNotFoundError:
        versions[m] = getattr(mod, "__version__", "?")
for m, v in versions.items():
    print(f"  {m:<14} {v}")
PY
}

if spin_pretty "importing echopype, echoregions, zarr, aalibrary" _verify_stack; then
    RESULTS[stack-verified]="all imports OK"
else
    problem "Stack verification failed. Check the error above; aa-* tools may not run until it's fixed."
    RESULTS[stack-verified]="FAILED"
fi


# ---------------------------------------------------------------------------
# 8. Jupyter kernel.
# ---------------------------------------------------------------------------

section "Adding a Jupyter kernel for this venv"
note "This makes 'venv313' selectable as a kernel inside Jupyter / VS Code notebooks."

spin_pretty "installing ipykernel" pip install ipykernel
spin_pretty "registering the venv313 kernel" \
    python -m ipykernel install --user --name=venv313 --display-name "venv313"
RESULTS[jupyter-kernel]="registered"


# ---------------------------------------------------------------------------
# 8a. Fetch the Examples notebook.
#
# A worked-examples notebook from AA-SI_GCPSetup that walks through the
# tools we just installed. Dropped in $HOME so it shows up at the top of
# the file tree the first time the user opens Jupyter / VS Code, with no
# digging required.
#
# We pull the *raw* GitHub URL (raw.githubusercontent.com), not the
# blob/main page — the blob URL returns HTML, which would save a useless
# webpage instead of the notebook JSON. Best-effort: a network failure
# warns and continues instead of aborting setup.
# ---------------------------------------------------------------------------

section "Fetching the Examples notebook"
note "Drops Examples.ipynb (from AA-SI_GCPSetup) into your home directory so you have a worked walkthrough of the aa-* tools ready to open in Jupyter."

EXAMPLES_NB_URL="https://raw.githubusercontent.com/nmfs-ost/AA-SI_GCPSetup/main/Examples.ipynb"
EXAMPLES_NB_PATH="$HOME/Examples.ipynb"

_fetch_examples_notebook() {
    curl -fsSL --connect-timeout 10 "$EXAMPLES_NB_URL" -o "$EXAMPLES_NB_PATH"
}

if spin_pretty "downloading Examples.ipynb to $EXAMPLES_NB_PATH" _fetch_examples_notebook; then
    success "Examples.ipynb is at $EXAMPLES_NB_PATH"
    RESULTS[examples-notebook]="downloaded"
else
    warn "couldn't download Examples.ipynb. You can fetch it manually from $EXAMPLES_NB_URL"
    RESULTS[examples-notebook]="skipped (network)"
fi


# ---------------------------------------------------------------------------
# 8b. Fetch the sample region.evr file.
#
# An Echoview region-definition file from AA-SI_GCPSetup that pairs
# with the sample .raw we fetch later — gives users a working region
# to feed into aa-evr without having to draw their own. Same approach
# as the Examples notebook above: pull from raw.githubusercontent.com
# (the blob/ URL would return HTML, not the file), drop in $HOME,
# best-effort on failure.
# ---------------------------------------------------------------------------

section "Fetching the sample region.evr file"
note "Drops region.evr (an Echoview region definition from AA-SI_GCPSetup) into your home directory so you have a working input ready for 'aa-evr'."

REGION_EVR_URL="https://raw.githubusercontent.com/nmfs-ost/AA-SI_GCPSetup/main/region.evr"
REGION_EVR_PATH="$HOME/region.evr"

_fetch_region_evr() {
    curl -fsSL --connect-timeout 10 "$REGION_EVR_URL" -o "$REGION_EVR_PATH"
}

if spin_pretty "downloading region.evr to $REGION_EVR_PATH" _fetch_region_evr; then
    success "region.evr is at $REGION_EVR_PATH"
    RESULTS[region-evr]="downloaded"
else
    warn "couldn't download region.evr. You can fetch it manually from $REGION_EVR_URL"
    RESULTS[region-evr]="skipped (network)"
fi


# ---------------------------------------------------------------------------
# 9. Jupyter ↔ aa-* startup glue.
#
# Two tiny IPython startup files so the aa-* tools work cleanly inside
# any Jupyter / VS Code notebook, in any environment, without per-cell
# boilerplate:
#
#   00-aa-path.py   prepends the kernel's own bin/ to PATH so that
#                   `!aa-sv`, `!aa-graph`, etc. resolve correctly even
#                   when Jupyter itself was launched from a different
#                   environment than the kernel.
#
#   01-aa-show.py   defines `aa_show()` globally — a one-liner helper
#                   that takes the captured output of `!!cmd`, grabs
#                   the artifact path (always the last stdout line per
#                   the aa-pipeline contract), and renders it inline
#                   if it's an image.
#
# These live under ~/.ipython/profile_default/startup/ which IPython
# loads automatically at the start of every kernel — so they apply to
# the venv313 kernel registered above and to any other kernel the user
# adds later.
# ---------------------------------------------------------------------------

section "Wiring Jupyter notebooks to the aa-* pipeline"
note "Drops two IPython startup files so '!aa-graph' finds your tools and 'aa_show(!!aa-graph file.nc)' renders the result inline. No notebook setup cells needed."

IPYTHON_STARTUP_DIR="$HOME/.ipython/profile_default/startup"
mkdir -p "$IPYTHON_STARTUP_DIR"

# 00-aa-path.py — fix `!aa-*` lookup inside Jupyter.
cat > "$IPYTHON_STARTUP_DIR/00-aa-path.py" <<'PYEOF'
"""Auto-prepend the kernel's own bin/ to PATH so `!cmd` finds tools
installed alongside the kernel's Python (e.g. aa-sv, aa-graph, etc.).

Without this, `!aa-sv` in a Jupyter cell fails with 'command not found'
when Jupyter itself was launched from a different env than the kernel
(extremely common: jupyter installed in base, kernel pointing at a venv).

Generated by AA-SI init.sh — re-running setup will overwrite this file.
"""
import os
import sys

_bin = os.path.dirname(sys.executable)
if _bin not in os.environ.get("PATH", "").split(os.pathsep):
    os.environ["PATH"] = _bin + os.pathsep + os.environ.get("PATH", "")
PYEOF
success "wrote $IPYTHON_STARTUP_DIR/00-aa-path.py  (PATH fix)"

# 01-aa-show.py — define aa_show() for inline pipeline output.
cat > "$IPYTHON_STARTUP_DIR/01-aa-show.py" <<'PYEOF'
"""Render the artifact produced by an aa-* pipeline inline.

Two ways to call:

    aa_show("aa-sv input.raw | aa-graph")
        Pass the pipeline as a string. aa_show runs it itself, then
        renders the last stdout line. Works with arbitrary pipes.

    out = !!aa-sv input.raw | aa-graph
    aa_show(out)
        Pass the captured output of !!cmd. The two-line form is the
        safe escape hatch when you're assembling a command from variables.

Why two forms? IPython's `!!cmd` shorthand is *only* recognized at
the top of a line or as the right-hand side of an assignment — NOT
inside function call arguments. So `aa_show(!!cmd)` raises SyntaxError.
Passing a string sidesteps that entirely.

The last stdout line of any aa-* tool is the artifact path (that's the
pipeline contract). aa_show grabs that last line and either displays
it inline (PNG/JPG/GIF) or prints it. The path is also returned so you
can chain further work in Python:

    png = aa_show("aa-sv input.raw | aa-graph")
    # png is now '/abs/path/to/file_Sv_graph.png'

Generated by AA-SI init.sh — re-running setup will overwrite this file.
"""
import os
import subprocess
import sys
from IPython.display import Image, display


def aa_show(arg):
    if isinstance(arg, str):
        # Run via subprocess so we keep stdout (= artifact path) and
        # stderr (= loguru noise) separate. ip.getoutput() merges them,
        # which lets a log line masquerade as the artifact path
        # whenever a pipeline stage fails.
        env = {**os.environ}
        # Match what !!cmd would have done: prepend the kernel's bin/
        # so tools installed in the kernel's env are found first.
        env["PATH"] = (
            os.path.dirname(sys.executable) + os.pathsep + env.get("PATH", "")
        )
        result = subprocess.run(
            arg,
            shell=True,
            executable="/bin/bash",
            capture_output=True,
            text=True,
            env=env,
        )
        if result.returncode != 0:
            print(f"aa_show: pipeline exited {result.returncode}.\n")
            if result.stderr.strip():
                print("--- stderr ---")
                print(result.stderr.rstrip())
            if result.stdout.strip():
                print("\n--- stdout ---")
                print(result.stdout.rstrip())
            return None
        out = result.stdout.splitlines()
    else:
        out = list(arg) if arg is not None else []

    # Drop blank trailing lines so out[-1] is the real last line.
    while out and not out[-1].strip():
        out.pop()

    if not out:
        print("(no output)")
        return None

    path = out[-1].strip()
    if path.endswith((".png", ".jpg", ".jpeg", ".gif")):
        display(Image(path))
    elif os.path.exists(path):
        print(path)
    else:
        # Last line isn't a file — pipeline probably succeeded but
        # didn't follow the "print artifact path on stdout" contract.
        # Show what we got so the user can debug.
        print("(last stdout line is not a file path — full stdout below)")
        print("\n".join(out))
        return None
    return path
PYEOF
success "wrote $IPYTHON_STARTUP_DIR/01-aa-show.py  (aa_show helper)"

RESULTS[jupyter-startup]="2 files installed"


# ---------------------------------------------------------------------------
# 10. Pre-seed aa-help config.
# ---------------------------------------------------------------------------

section "Configuring aa-help"
note "'aa-help' is a Vertex-AI assistant for the aa-* tools. It reads docs from ~/aa-docs and answers questions in your terminal. We'll write a default config so it works immediately."

AA_HELP_CONFIG_DIR="$HOME/.config/aalibrary"
AA_HELP_CONFIG="$AA_HELP_CONFIG_DIR/aa_help.toml"
mkdir -p "$AA_HELP_CONFIG_DIR"

if [[ ! -f "$AA_HELP_CONFIG" ]]; then
    project_id="${GOOGLE_CLOUD_PROJECT:-}"
    cat > "$AA_HELP_CONFIG" <<TOML
[aa_help]
project_id = "$project_id"
location = "us-central1"
model = "gemini-2.5-flash"
temperature = 0.2
max_output_tokens = 2048
knowledge_dirs = [
  "$AA_DOCS_HOME",
]
extra_system_prompt = ""
rag_top_k = 6
rag_max_chars = 30000
file_scan_root = ""
file_scan_exclude = []
file_index_ttl_seconds = 300
TOML
    if [[ -z "$project_id" ]]; then
        warn "no GCP project ID in your environment — run 'aa-help --setup' once to fill it in."
        RESULTS[aa-help]="config (project ID needed)"
    else
        success "aa-help is configured against project '$project_id'."
        RESULTS[aa-help]="configured"
    fi
else
    success "aa-help already had a config file — leaving your settings alone."
    RESULTS[aa-help]="kept your config"
fi


# ---------------------------------------------------------------------------
# 11. AA-SI Workbench (browser-based workspace).
#
# The Workbench drives the same aa-* tools installed above — it is an
# orchestrator, not a separate stack — so it must live in THIS venv, where
# aalibrary is importable.
#
# Three things make this step unlike the pip installs above:
#
#   1) It is installed EDITABLE (-e) from a clone we keep at
#      ~/AA-SI_Workbench. The launcher finds the compiled UI by walking up
#      from the installed package to a directory holding both frontend/ and
#      backend/. A regular install lands in site-packages, finds no such
#      siblings, and cannot serve the UI. The clone has to stay put.
#
#   2) It is installed with --no-deps. Steps 7-7b already installed
#      numpy/xarray/echopype/boto3 and settled the zarr pin against
#      aalibrary's stale zarr==2.8.3. Handing pip that same conflict again
#      makes its resolver backtrack through echopype releases for tens of
#      minutes, and on Python 3.13 it can land on a version with no wheel and
#      start compiling from source. So we install the package alone and then
#      add only the web dependencies the Workbench introduces on top
#      (plus google-cloud-storage, which the Derived panel needs to list the
#      derived-assets bucket).
#
#   3) The browser UI is TypeScript that npm/Vite compiles once into three
#      static files. Node is needed ONLY for that build, never at runtime —
#      at runtime it is a single Python process serving those files next to
#      /api on one port. We build here so the first launch is instant and a
#      build failure surfaces during setup rather than in front of a user.
#      If Node is unavailable we skip it; `aa-workbench` builds on first
#      launch instead.
# ---------------------------------------------------------------------------

section "Installing the AA-SI Workbench"
note "A browser-based workspace for the aa-* tools: browse NCEI surveys, assemble processing pipelines, and view results. It installs into this venv and pre-compiles its UI (about 2 minutes) so the first launch is instant."

WORKBENCH_DIR="$HOME/AA-SI_Workbench"
WORKBENCH_REPO="https://github.com/nmfs-ost/AA-SI_Workbench"
# Written by _clone_or_update_workbench (which spin_pretty runs in a
# subshell) when it leaves the user's checkout as it is, and why.
WORKBENCH_KEPT="$(mktemp "${TMPDIR:-/tmp}/aa-setup-workbench.XXXXXX")"

_clone_or_update_workbench() {
    # Never let git block on a credential prompt. spin_pretty redirects output
    # to a log file, so an interactive "Username for https://github.com:"
    # prompt is invisible AND unanswerable — setup would hang forever on a
    # private or missing repo. These two make git fail fast instead, so the
    # error below actually reaches the user.
    export GIT_TERMINAL_PROMPT=0
    export GIT_ASKPASS=/bin/true

    if [[ -d "$WORKBENCH_DIR/.git" ]]; then
        # --ff-only refuses to invent a merge, which is right — but it also
        # fails hard when the remote history was rewritten (force-push, repo
        # recreated); re-cloning is the way out of that. But this folder is
        # often the user's own working clone as well, and a pull also fails
        # when they have uncommitted edits to incoming files, or commits of
        # their own not on GitHub yet. Those must never be deleted: re-clone
        # only a checkout that holds nothing of theirs, else leave it as it is.
        if git -C "$WORKBENCH_DIR" pull --ff-only; then
            return 0
        fi
        local mine="" ahead
        if [[ -n "$(git -C "$WORKBENCH_DIR" status --porcelain 2>/dev/null)" ]]; then
            mine="uncommitted changes or untracked files"
        fi
        if git -C "$WORKBENCH_DIR" fetch -q origin 2>/dev/null; then
            ahead=$(git -C "$WORKBENCH_DIR" rev-list --count '@{upstream}..HEAD' 2>/dev/null) \
                || ahead="unknown"
            if [[ "$ahead" != "0" ]]; then
                mine="${mine:+$mine, and }commits GitHub doesn't have"
            fi
        else
            mine="${mine:+$mine; }no way to compare it with GitHub"
        fi
        if [[ -n "$mine" ]]; then
            echo "pull failed, and $WORKBENCH_DIR has $mine — left exactly as it is"
            printf '%s\n' "$mine" > "$WORKBENCH_KEPT"
            return 0
        fi
        echo "pull failed (history rewritten?), and nothing in the checkout is yours — re-cloning"
        rm -rf "$WORKBENCH_DIR"
    fi
    git clone "$WORKBENCH_REPO" "$WORKBENCH_DIR" || return 1

    # The repo must have backend/ at its root. If someone published the parent
    # folder by mistake, everything downstream fails in confusing ways.
    if [[ ! -f "$WORKBENCH_DIR/backend/pyproject.toml" ]]; then
        echo "clone has no backend/pyproject.toml at its root:"
        ls -1 "$WORKBENCH_DIR" | head
        return 1
    fi
}

_install_workbench() {
    # `&&`, not two statements: a shell function returns the exit code of its
    # LAST command, so without this a failed editable install is masked by the
    # dependency install succeeding — and the step reports a green tick.
    pip install --no-cache-dir --no-deps -e "$WORKBENCH_DIR/backend" \
        && pip install --no-cache-dir \
            "fastapi>=0.110" "uvicorn[standard]>=0.29" "pydantic>=2.6" \
            "boto3>=1.34" "google-cloud-storage>=2.14"
}

_verify_workbench() {
    python -c "import aa_si_workbench, aa_si_workbench.api.main; print('workbench', aa_si_workbench.__version__)"
}

if spin_pretty "fetching the Workbench source" _clone_or_update_workbench \
        && spin_pretty "installing the Workbench into venv313" _install_workbench \
        && spin_pretty "verifying the Workbench imports" _verify_workbench; then
    RESULTS[workbench]="installed"
    if [[ -s "$WORKBENCH_KEPT" ]]; then
        warn "$WORKBENCH_DIR couldn't be updated and has $(cat "$WORKBENCH_KEPT"), so it was left exactly as it is (installed as it stands). To update it: commit and push (or stash) your changes, then 'git -C $WORKBENCH_DIR pull --ff-only', or run aa-setup again. (If you're sure nothing in it is yours, delete the folder and run aa-setup again to get a fresh copy.)"
        RESULTS[workbench]="installed (your checkout, not updated)"
    fi
    rm -f "$WORKBENCH_KEPT"

    # Compile the browser UI. Build-time only — nothing below runs again
    # when the user launches the Workbench.
    if ! command -v npm >/dev/null 2>&1; then
        note "Node.js isn't present. It's needed once to compile the UI (never to run it), so we'll try to install it."
        spin_pretty "installing Node.js (one-time, build only)" \
            sudo apt-get install -y -qq nodejs npm || true
    fi

    if command -v npm >/dev/null 2>&1; then
        if spin_pretty "compiling the Workbench UI (1-2 min, one-time)" aa-workbench build; then
            RESULTS[workbench-ui]="pre-built"
        else
            warn "the UI didn't compile. 'aa-workbench' will retry the build on first launch."
            RESULTS[workbench-ui]="deferred to first launch"
        fi
    else
        warn "no Node.js available — skipping the UI build. 'aa-workbench' will build it on first launch (needs Node 18+)."
        RESULTS[workbench-ui]="deferred to first launch"
    fi
else
    problem "the Workbench didn't install. If the clone failed, check that $WORKBENCH_REPO is reachable from this machine — a private repo needs 'gh auth login' here first. Your aa-* command-line tools are unaffected."
    RESULTS[workbench]="FAILED"
    rm -f "$WORKBENCH_KEPT"
fi


# ---------------------------------------------------------------------------
# 12. Fetch a sample raw acoustic data file.
#
# Run this almost last so any auth-related failure surfaces only after
# every other step has finished — nothing earlier needs GCP creds, so
# there's no reason to gate the whole script on an interactive login.
#
# aa-raw reads from a Google Cloud bucket, which needs Application
# Default Credentials. On the GCP images this script is meant for,
# ADC are already provisioned from the image itself, so this step is
# non-interactive and just works. We deliberately do NOT call
# `gcloud auth application-default login` preemptively — on those
# images it would trigger a redundant interactive flow for no benefit,
# and on images where it IS needed, the user only needs to run it once
# (the credentials persist), so we'd rather they discover that via a
# clear failure message here than be prompted up front every time.
#
# Best-effort: a failure here won't stop setup. The if/else handles
# the non-zero exit cleanly under `set -e`.
# ---------------------------------------------------------------------------

section "Fetching a sample EK60 .raw file"
note "Pulls one file from the Bigelow HB0905 survey via 'aa-raw' so you have real data to try the tools against. Uses your existing GCP credentials — no separate login step. Best-effort: a failure here won't stop setup."

_fetch_sample_raw() {
    aa-raw --file_name D20090916-T132105.raw \
           --ship_name Henry_B._Bigelow \
           --survey_name HB0905 \
           --sonar_model EK60 \
           --file_download_directory Henry_B._Bigelow_HB0905_EK60_NCEI
}

if spin_pretty "downloading D20090916-T132105.raw via aa-raw" _fetch_sample_raw; then
    RESULTS[sample-raw]="downloaded"
else
    warn "couldn't fetch the sample .raw file. If the error above mentions credentials, ADC, or auth, run 'gcloud auth application-default login' once and then re-run the aa-raw command from this section of the script."
    RESULTS[sample-raw]="failed"
fi


# ---------------------------------------------------------------------------
# 12a. Mount the prod data bucket read-only (Cloud Storage FUSE).
#
# Makes gs://ggn-nmfs-aa-prod-1-data readable as ordinary files at
# ~/ggn-nmfs-aa-prod-1-data, so tools and notebooks can open prod data where
# it sits instead of downloading it first. The mount is read-only, so
# nothing on the workstation can change or delete prod objects through it.
#
# Cloud Workstations keep only /home across restarts. The gcsfuse package,
# its apt repo and the mount itself all live outside /home, so every
# restart wipes them. This script deletes itself afterwards and can't put
# them back. The work is therefore done by a small helper,
# ~/.local/bin/aa-mount-prod, which does persist. It installs gcsfuse if
# it's missing, mounts the bucket if it isn't mounted, and is safe to run
# at any time. A block added to ~/.bashrc runs it in the background when a
# terminal opens, so the mount comes back on its own after a restart.
# Scripts that need the data can call it as a "make sure it's there" step:
#
#     PROD=$(aa-mount-prod) || exit 1    # waits until mounted, prints path
#
# Changes from the standalone gcsfuse installer this section replaces:
#   - The apt signing key goes in /usr/share/keyrings and the repo is
#     pinned to it with signed-by=, as in Google's current install docs.
#     `apt-key add` is deprecated and gone from newer Debian/Ubuntu releases.
#   - --implicit-dirs is on. Without it, folders that exist only as object
#     name prefixes (the usual case for data uploaded by scripts or gsutil)
#     don't appear under the mount.
#   - The mount point is an absolute path, and a healthy existing mount is
#     left alone, so re-running is safe.
#   - Failures are reported, not swallowed. Setup continues either way, and
#     the summary table shows what happened.
#
# This runs after the sample-.raw fetch because mounting, like aa-raw,
# needs GCP credentials.
# ---------------------------------------------------------------------------

PROD_BUCKET="ggn-nmfs-aa-prod-1-data"
PROD_MOUNT_POINT="$HOME/$PROD_BUCKET"
AA_MOUNT_HELPER="$HOME/.local/bin/aa-mount-prod"

section "Mounting the prod data bucket (read-only)"
note "Makes gs://$PROD_BUCKET browsable at ~/$PROD_BUCKET without downloading anything. It's read-only, so nothing here can change prod data, and it re-mounts on its own after a workstation restart."

mkdir -p "$(dirname "$AA_MOUNT_HELPER")" "$HOME/.cache"

# The helper is written from a quoted heredoc (nothing expands here), then
# sed fills in the two @PLACEHOLDERS@ so the bucket and path are defined in
# one place: the variables above.
sed -e "s|@PROD_BUCKET@|$PROD_BUCKET|g" \
    -e "s|@PROD_MOUNT_POINT@|$PROD_MOUNT_POINT|g" \
    > "$AA_MOUNT_HELPER" <<'SHEOF'
#!/usr/bin/env bash
# aa-mount-prod: keep gs://@PROD_BUCKET@ mounted read-only at
# @PROD_MOUNT_POINT@
#
#   aa-mount-prod [mount]   install gcsfuse if missing, mount if not mounted,
#                           then print the mount path on stdout
#   aa-mount-prod install   only make sure gcsfuse is installed
#   aa-mount-prod status    print the mount state; exit 0 if mounted, 1 if not
#   aa-mount-prod unmount   unmount
#
# Safe to run at any time, as often as you like. In a script, use it as a
# "make sure the data is there" step:
#
#   PROD=$(aa-mount-prod) || exit 1
#   ls "$PROD"
#
# Why this exists: Cloud Workstations keep only /home across restarts, so
# gcsfuse (under /usr), its apt repo (under /etc) and the mount itself are
# gone after every restart. This helper lives in ~/.local/bin, which
# persists, and puts them back. ~/.bashrc runs it in the background when a
# terminal opens.
#
# Set AA_PROD_BUCKET / AA_PROD_MOUNT to point it at a different bucket/path.
#
# Written by AA-SI init.sh. Re-running setup overwrites this file.

set -euo pipefail

BUCKET="${AA_PROD_BUCKET:-@PROD_BUCKET@}"
MOUNT_POINT="${AA_PROD_MOUNT:-@PROD_MOUNT_POINT@}"
KEYRING=/usr/share/keyrings/cloud.google.asc
SOURCES=/etc/apt/sources.list.d/gcsfuse.list
LOCK_FILE="$HOME/.cache/aa-mount-prod.lock"

log() { printf 'aa-mount-prod: %s\n' "$*" >&2; }

# With no terminal to type a password into (the ~/.bashrc hook, init.sh's
# spinner), a sudo prompt would hang forever. `sudo -n` fails fast instead.
if [[ -t 0 ]]; then SUDO=(sudo); else SUDO=(sudo -n); fi
apt_get() { "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get "$@"; }

# "Listed" means the kernel has something mounted there. "Healthy" means it
# also responds. If the gcsfuse process behind a mount dies, the mount stays
# listed but every access fails with "Transport endpoint is not connected".
is_listed()  { grep -qs " $MOUNT_POINT " /proc/mounts; }
is_healthy() { is_listed && stat "$MOUNT_POINT" >/dev/null 2>&1; }

fusermount_bin() { command -v fusermount3 || command -v fusermount; }

take_lock() {
    # Several terminals opening at once (typical right after a restart)
    # would otherwise race to install and mount. Later callers wait here,
    # then find the work already done.
    command -v flock >/dev/null 2>&1 || return 0
    mkdir -p "$(dirname "$LOCK_FILE")"
    exec 9>"$LOCK_FILE"
    if ! flock -w 300 9; then
        log "another aa-mount-prod has been running for 5 minutes; giving up."
        exit 1
    fi
}

install_gcsfuse() {
    if ! command -v gcsfuse >/dev/null 2>&1; then
        local codename
        # shellcheck source=/dev/null
        codename=$( (. /etc/os-release && echo "${VERSION_CODENAME:-}") 2>/dev/null || true)
        if [[ -z "$codename" ]]; then
            codename=$(lsb_release -cs 2>/dev/null || true)
        fi
        if [[ -z "$codename" ]]; then
            log "can't tell which Debian/Ubuntu release this is, so can't pick a gcsfuse repo."
            return 1
        fi
        log "installing gcsfuse from Google's gcsfuse-$codename apt repo..."

        if ! curl -fsSL --connect-timeout 10 https://packages.cloud.google.com/apt/doc/apt-key.gpg \
                | "${SUDO[@]}" tee "$KEYRING" >/dev/null; then
            log "couldn't download Google's apt signing key."
            return 1
        fi
        echo "deb [signed-by=$KEYRING] https://packages.cloud.google.com/apt gcsfuse-$codename main" \
            | "${SUDO[@]}" tee "$SOURCES" >/dev/null

        # Other sources on the image can fail to refresh (init.sh step 1
        # removes one, but a restart brings it back). Don't stop on that:
        # the install below is the real test.
        apt_get update -qq || log "apt-get update reported errors; trying the install anyway."
        if ! apt_get install -y -qq gcsfuse; then
            # Most likely Google doesn't publish gcsfuse for this release.
            # Remove the source so it can't break later apt-get updates.
            "${SUDO[@]}" rm -f "$SOURCES"
            log "gcsfuse didn't install. Is there a gcsfuse-$codename repo for this release?"
            return 1
        fi
    fi

    # Mounting as a regular user goes through fusermount. The gcsfuse
    # package normally pulls it in; this makes sure.
    if ! fusermount_bin >/dev/null; then
        apt_get update -qq || true
        if ! apt_get install -y -qq fuse3; then
            log "couldn't install fuse3, which provides fusermount3."
            return 1
        fi
    fi
}

do_mount() {
    if is_healthy; then
        echo "$MOUNT_POINT"
        return 0
    fi
    if is_listed; then
        log "clearing a dead mount at $MOUNT_POINT"
        local fm
        fm=$(fusermount_bin) && "$fm" -uz "$MOUNT_POINT" 2>/dev/null \
            || "${SUDO[@]}" umount -l "$MOUNT_POINT" \
            || true
    fi

    install_gcsfuse || return 1
    mkdir -p "$MOUNT_POINT"

    log "mounting gs://$BUCKET at $MOUNT_POINT (read-only)..."
    # gcsfuse leaves a background process running to serve the mount, and
    # that process inherits our open file descriptors. So:
    #   - its output goes to a temp file, not our stdout, so a caller doing
    #     PROD=$(aa-mount-prod) never waits on that process;
    #   - 9>&- closes the lock fd for it. Otherwise it would hold the lock
    #     for as long as the mount lives, and every later run would stall.
    local out rc=0
    out=$(mktemp)
    gcsfuse -o ro --implicit-dirs "$BUCKET" "$MOUNT_POINT" \
        </dev/null >"$out" 2>&1 9>&- || rc=$?
    if (( rc != 0 )); then
        tail -n 20 "$out" >&2
        rm -f "$out"
        log "mount failed (exit $rc)."
        return "$rc"
    fi
    rm -f "$out"
    echo "$MOUNT_POINT"
}

do_unmount() {
    if ! is_listed; then
        log "nothing is mounted at $MOUNT_POINT"
        return 0
    fi
    local fm
    if ! fm=$(fusermount_bin); then
        log "fusermount not found; can't unmount."
        return 1
    fi
    "$fm" -u "$MOUNT_POINT"
}

case "${1:-mount}" in
    mount)
        # Fast path: already mounted means no lock and no waiting.
        if is_healthy; then echo "$MOUNT_POINT"; exit 0; fi
        take_lock
        do_mount
        ;;
    install)
        take_lock
        install_gcsfuse
        gcsfuse --version >&2 || true
        ;;
    status)
        if is_healthy; then
            echo "mounted: gs://$BUCKET at $MOUNT_POINT (read-only)"
        elif is_listed; then
            echo "broken: $MOUNT_POINT is mounted but not responding. Run 'aa-mount-prod' to fix it."
            exit 1
        else
            echo "not mounted: gs://$BUCKET. Run 'aa-mount-prod' to mount it."
            exit 1
        fi
        ;;
    unmount|umount)
        do_unmount
        ;;
    -h|--help|help)
        sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"
        ;;
    *)
        log "unknown command '$1'. Use: mount, install, status, unmount."
        exit 2
        ;;
esac
SHEOF
chmod +x "$AA_MOUNT_HELPER"
success "wrote $AA_MOUNT_HELPER  (install + mount helper)"

# Re-mount hook in ~/.bashrc. Any block from an earlier run is removed
# first, so re-running setup replaces it instead of stacking copies.
BASHRC="$HOME/.bashrc"
touch "$BASHRC"
sed -i '/^# >>> AA-SI prod bucket mount >>>$/,/^# <<< AA-SI prod bucket mount <<<$/d' "$BASHRC"
cat >> "$BASHRC" <<'RCEOF'
# >>> AA-SI prod bucket mount >>>
# Cloud Workstations wipe everything outside /home on restart, including
# gcsfuse and the read-only mount of the prod data bucket. This puts them
# back in the background when a terminal opens. Right after a restart it
# can take a minute while gcsfuse reinstalls; otherwise it's instant.
# Log: ~/.cache/aa-mount-prod.log. Written by AA-SI init.sh; re-running
# setup replaces this block.
if [[ $- == *i* && -x "$HOME/.local/bin/aa-mount-prod" ]] \
        && ! "$HOME/.local/bin/aa-mount-prod" status >/dev/null 2>&1; then
    mkdir -p "$HOME/.cache"
    ( "$HOME/.local/bin/aa-mount-prod" mount </dev/null >>"$HOME/.cache/aa-mount-prod.log" 2>&1 & )
fi
# <<< AA-SI prod bucket mount <<<
RCEOF
success "added a re-mount hook to ~/.bashrc  (brings the mount back after restarts)"

if spin_pretty "installing Cloud Storage FUSE (gcsfuse)" "$AA_MOUNT_HELPER" install; then
    gcsfuse_version=$(gcsfuse --version 2>/dev/null | head -n 1 | awk '{print $3}' || true)
    RESULTS[gcsfuse]="installed (${gcsfuse_version:-version unknown})"

    if spin_pretty "mounting gs://$PROD_BUCKET read-only" "$AA_MOUNT_HELPER" mount; then
        success "prod data is at $PROD_MOUNT_POINT (read-only)"
        RESULTS[prod-mount]="mounted read-only"
    else
        warn "couldn't mount gs://$PROD_BUCKET. If the error above mentions permission or 403, this account can't read that bucket yet: ask for access, then run 'aa-mount-prod'. If it mentions credentials, run 'gcloud auth application-default login' once, then 'aa-mount-prod'."
        RESULTS[prod-mount]="failed"
    fi
else
    warn "gcsfuse didn't install, so the prod bucket isn't mounted. Run 'aa-mount-prod' later to retry; it prints its errors directly."
    RESULTS[gcsfuse]="FAILED"
    RESULTS[prod-mount]="skipped (no gcsfuse)"
fi


# ---------------------------------------------------------------------------
# 13. Closing block.
# ===========================================================================

if [[ $PLAIN_MODE -eq 0 ]]; then
    summary_rows=$(printf '%s\n' "${!RESULTS[@]}" | sort | while read -r k; do
        printf '| %-22s | %s |\n' "$k" "${RESULTS[$k]}"
    done)
    summary=$(printf '| %-22s | %s |\n| %s | %s |\n%s' \
        "Step" "Outcome" \
        "----------------------" "------------------------------" \
        "$summary_rows")

    gum style --border rounded --border-foreground 39 --padding "1 2" \
        --margin "2 0 1 0" --foreground 252 \
        "$summary"

    gum style --bold --foreground 39 --margin "1 0" "You're all set."
    gum style --foreground 252 --margin "0 0 0 2" \
        "Your AA-SI environment is installed and ready. Here's what to do first:" \
        "" \
        "  1.  cd ~                                        # drop into your home dir" \
        "  2.  aa-help --reindex                           # build the local knowledge DB (one-time)" \
        "  3.  aa-help \"what does aa-mvbs do?\"             # try it" \
        "  4.  aa-workbench --open                         # open the browser workspace" \
        "  5.  ls ~/ggn-nmfs-aa-prod-1-data                # browse prod data (read-only)" \
        "" \
        "(GCP credentials are read from your environment. If aa-raw or aa-help complain about auth, run 'gcloud auth application-default login' once.)" \
        "" \
        "The prod bucket re-mounts on its own after a workstation restart, as soon as you open a terminal. 'aa-mount-prod status' checks it; 'aa-mount-prod' mounts it on demand." \
        "" \
        "Day-to-day, you'll mostly use 'aa-help' for guidance and the 'aa-*'" \
        "commands for actual data processing. 'aa-help --help' lists everything." \
        "" \
        "In Jupyter / VS Code notebooks, render any pipeline's output inline with:" \
        "" \
        "    aa_show(\"aa-sv input.raw | aa-graph\")" \
        "" \
        "(Both the PATH fix and the 'aa_show' helper are pre-installed — no setup cells needed.)"
    gum style --foreground 245 --margin "1 0" \
        "Workbench source:     $WORKBENCH_DIR" \
        "Knowledge directory:  $AA_DOCS_HOME" \
        "Repo prompts cache:   $REPO_PROMPTS_DIR" \
        "aa-help config:       $AA_HELP_CONFIG" \
        "IPython startup:      $IPYTHON_STARTUP_DIR" \
        "Prod data (ro):       $PROD_MOUNT_POINT" \
        "Mount helper:         $AA_MOUNT_HELPER"
else
    printf '\n=== Setup summary ===\n\n'
    for k in $(printf '%s\n' "${!RESULTS[@]}" | sort); do
        printf '  %-22s %s\n' "$k" "${RESULTS[$k]}"
    done
    cat <<EOF

You're all set. Here's what to do first:

  1.  cd ~                                        # drop into your home dir
  2.  aa-help --reindex                           # build the local knowledge DB
  3.  aa-help "what does aa-mvbs do?"             # try it
  4.  aa-workbench --open                         # open the browser workspace
  5.  ls ~/ggn-nmfs-aa-prod-1-data                # browse prod data (read-only)

(GCP credentials are read from your environment. If aa-raw or aa-help
complain about auth, run 'gcloud auth application-default login' once.)

The prod bucket re-mounts on its own after a workstation restart, as soon
as you open a terminal. 'aa-mount-prod status' checks it; 'aa-mount-prod'
mounts it on demand.

Day-to-day, you'll mostly use 'aa-help' for guidance and the 'aa-*' commands
for actual data processing. 'aa-help --help' lists everything.

In Jupyter / VS Code notebooks, render any pipeline's output inline with:

    aa_show("aa-sv input.raw | aa-graph")

(Both the PATH fix and the 'aa_show' helper are pre-installed — no setup
cells needed.)

Workbench source:     $WORKBENCH_DIR
Knowledge directory:  $AA_DOCS_HOME
Repo prompts cache:   $REPO_PROMPTS_DIR
aa-help config:       $AA_HELP_CONFIG
IPython startup:      $IPYTHON_STARTUP_DIR
Prod data (ro):       $PROD_MOUNT_POINT
Mount helper:         $AA_MOUNT_HELPER
EOF
fi


# ---------------------------------------------------------------------------
# 14. Self-delete.
#
# Setup is one-shot — re-running it is a footgun (it would re-prompt for
# auth and re-download the sample .raw file). With `set -e` in effect,
# we only get here when every preceding step succeeded, so it's safe to
# remove ourselves now. If the script was piped from stdin (e.g.
# `curl ... | bash`) BASH_SOURCE[0] won't be a real file and the -f
# guard makes this a no-op.
# ---------------------------------------------------------------------------

SCRIPT_PATH="${BASH_SOURCE[0]:-$0}"
if [[ -f "$SCRIPT_PATH" ]]; then
    if rm -f -- "$SCRIPT_PATH" 2>/dev/null; then
        info "removed $SCRIPT_PATH (one-shot setup is complete)."
    else
        warn "couldn't remove $SCRIPT_PATH — you can delete it manually."
    fi
fi
