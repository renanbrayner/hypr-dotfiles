#!/bin/bash
# Instala o hyprwhspr customizado em espaço de usuário:
#   - hyprwhspr v1.59.0 em ~/.local/share/hyprwhspr (sem sudo)
#   - venv próprio com onnx-asr 0.12.0 (pin necessário para o hyprwhspr 1.59.0)
#   - patches locais (OSD Dracula compacto com sombra, ícones do tray)
#   - config, tema, hook de limpeza e wrappers em ~/.local/bin
#   - modelo Parakeet TDT 0.6B v3 (multi-idioma PT/EN, roda na CPU) e serviço systemd de usuário
#
# A chave do CommandCode NÃO fica no dotfiles: este script apenas garante que
# ~/.config/hyprwhspr/cmdcode.key exista vazio (modo 600) para você colar a sua.
set -euo pipefail

cd "$(dirname "$0")" || exit 1
DOTFILES_DIR="$(cd .. && pwd)"
ASSETS="$DOTFILES_DIR/modules/hyprwhspr"

DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/hyprwhspr"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hyprwhspr"
BIN_DIR="$HOME/.local/bin"
VERSION="v1.59.0"
ONNX_ASR_VERSION="0.12.0"
MODEL="nemo-parakeet-tdt-0.6b-v3"

FORCE=0
if [ "${1:-}" = "--force" ]; then
    FORCE=1
fi

say() { printf '\033[1;34m[hyprwhspr]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[hyprwhspr] erro:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Dependências do sistema (instaladas via paru somente se faltarem)
# ---------------------------------------------------------------------------
for cmd in python3 curl git systemctl tar; do
    command -v "$cmd" >/dev/null 2>&1 || fail "comando obrigatório não encontrado: $cmd"
done

SYSTEM_DEPS=()
command -v wtype >/dev/null 2>&1 || SYSTEM_DEPS+=(wtype)
command -v wl-copy >/dev/null 2>&1 || SYSTEM_DEPS+=(wl-clipboard)
command -v notify-send >/dev/null 2>&1 || SYSTEM_DEPS+=(libnotify)
python3 -c 'import gi, cairo' >/dev/null 2>&1 || SYSTEM_DEPS+=(python-gobject python-cairo)
python3 -c "import gi; gi.require_version('Gtk4LayerShell', '1.0'); from gi.repository import Gtk4LayerShell" >/dev/null 2>&1 || SYSTEM_DEPS+=(gtk4-layer-shell)
python3 -c 'import ctypes.util, sys; sys.exit(0 if ctypes.util.find_library("portaudio") else 1)' >/dev/null 2>&1 || SYSTEM_DEPS+=(portaudio)

if [ "${#SYSTEM_DEPS[@]}" -gt 0 ]; then
    if command -v paru >/dev/null 2>&1; then
        say "Instalando dependências do sistema: ${SYSTEM_DEPS[*]}"
        paru -S --needed --noconfirm "${SYSTEM_DEPS[@]}"
    else
        fail "Faltam dependências (${SYSTEM_DEPS[*]}) e o paru não está disponível"
    fi
fi

# ---------------------------------------------------------------------------
# Código do hyprwhspr (layout equivalente ao pacote AUR, em ~/.local/share)
# ---------------------------------------------------------------------------
if [ ! -f "$DATA_DIR/lib/cli.py" ] || [ "$FORCE" -eq 1 ]; then
    say "Baixando hyprwhspr ${VERSION} do GitHub..."
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    curl -fsSL "https://github.com/goodroot/hyprwhspr/archive/refs/tags/${VERSION}.tar.gz" \
        -o "$TMP_DIR/hyprwhspr.tar.gz"
    mkdir -p "$TMP_DIR/src"
    tar -xzf "$TMP_DIR/hyprwhspr.tar.gz" -C "$TMP_DIR/src" --strip-components=1
    mkdir -p "$DATA_DIR"
    rm -rf "$DATA_DIR/lib" "$DATA_DIR/bin" "$DATA_DIR/config" "$DATA_DIR/share"
    cp -a "$TMP_DIR/src/lib" "$TMP_DIR/src/bin" "$TMP_DIR/src/config" "$TMP_DIR/src/share" "$DATA_DIR/"
    cp -a "$TMP_DIR/src/README.md" "$TMP_DIR/src/LICENSE" "$TMP_DIR/src"/requirements*.txt "$DATA_DIR/"
    chmod +x "$DATA_DIR/bin/hyprwhspr" "$DATA_DIR/config/hyprland/hyprwhspr-tray.sh" 2>/dev/null || true
else
    say "Fonte já presente em $DATA_DIR (use --force para rebaixar ${VERSION})"
fi

# ---------------------------------------------------------------------------
# Customizações locais (patches aplicados sobre o código instalado)
# ---------------------------------------------------------------------------
say "Aplicando customizações do OSD (tema Dracula, cantos, sombra) e do tray..."
install -m 644 "$ASSETS/patches/window.py" "$DATA_DIR/lib/mic_osd/window.py"
install -m 644 "$ASSETS/patches/main.py" "$DATA_DIR/lib/mic_osd/main.py"
install -m 644 "$ASSETS/patches/base.py" "$DATA_DIR/lib/mic_osd/visualizations/base.py"
install -m 644 "$ASSETS/patches/tray_icon.py" "$DATA_DIR/lib/src/tray_icon.py"

# ---------------------------------------------------------------------------
# Ambiente Python isolado
# ---------------------------------------------------------------------------
if [ ! -x "$DATA_DIR/venv/bin/python" ] || [ "$FORCE" -eq 1 ]; then
    if [ "$FORCE" -eq 1 ]; then
        rm -rf "$DATA_DIR/venv"
    fi
    say "Criando venv em $DATA_DIR/venv..."
    python3 -m venv --system-site-packages "$DATA_DIR/venv"
fi

say "Instalando dependências Python (onnx-asr ${ONNX_ASR_VERSION} fixado para o Parakeet)..."
"$DATA_DIR/venv/bin/python" -m pip install --quiet --upgrade pip wheel
"$DATA_DIR/venv/bin/python" -m pip install --quiet \
    -r "$DATA_DIR/requirements.txt" \
    -r "$DATA_DIR/requirements-cli.txt" \
    "onnx-asr[cpu,hub]==${ONNX_ASR_VERSION}"

# ---------------------------------------------------------------------------
# Wrappers em ~/.local/bin
# ---------------------------------------------------------------------------
mkdir -p "$BIN_DIR"
install -m 755 "$ASSETS/bin/hyprwhspr" "$BIN_DIR/hyprwhspr"
install -m 755 "$ASSETS/bin/hyprwhspr-dictate" "$BIN_DIR/hyprwhspr-dictate"

# ---------------------------------------------------------------------------
# Configuração, tema e hook de limpeza (a chave NUNCA é copiada do dotfiles)
# ---------------------------------------------------------------------------
if [ -L "$CONFIG_DIR" ]; then
    fail "$CONFIG_DIR é um symlink; remova-o antes (a chave não deve morar dentro do dotfiles)"
fi
mkdir -p "$CONFIG_DIR/theme"

TMP_CONFIG="$(mktemp)"
sed "s|@HOME@|$HOME|g" "$ASSETS/config.json" > "$TMP_CONFIG"
if [ -f "$CONFIG_DIR/config.json" ] && ! cmp -s "$TMP_CONFIG" "$CONFIG_DIR/config.json"; then
    BACKUP="$CONFIG_DIR/config.json.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$CONFIG_DIR/config.json" "$BACKUP"
    say "Configuração anterior salva em $BACKUP"
fi
install -m 600 "$TMP_CONFIG" "$CONFIG_DIR/config.json"
rm -f "$TMP_CONFIG"

install -m 644 "$ASSETS/theme/mic-osd.css" "$CONFIG_DIR/theme/mic-osd.css"
install -m 755 "$ASSETS/cleanup.py" "$CONFIG_DIR/cleanup.py"

if [ ! -f "$CONFIG_DIR/cmdcode.key" ]; then
    install -m 600 /dev/null "$CONFIG_DIR/cmdcode.key"
else
    chmod 600 "$CONFIG_DIR/cmdcode.key"
fi

# Pede a chave na instalação (sem eco e sem exibir no terminal). A chave fica
# somente em ~/.config/hyprwhspr/cmdcode.key, nunca no dotfiles.
if [ ! -s "$CONFIG_DIR/cmdcode.key" ]; then
    if [ -t 0 ]; then
        printf '\033[1;34m[hyprwhspr]\033[0m Cole a chave de API do CommandCode (será salva só em %s, modo 600).\n' "$CONFIG_DIR/cmdcode.key"
        printf 'Chave (deixe em branco para pular): '
        IFS= read -r -s CMDCODE_KEY || CMDCODE_KEY=""
        printf '\n'
        CMDCODE_KEY="$(printf '%s' "${CMDCODE_KEY:-}" | tr -d '[:space:]')"
        if [ -n "$CMDCODE_KEY" ]; then
            printf '%s' "$CMDCODE_KEY" > "$CONFIG_DIR/cmdcode.key"
            chmod 600 "$CONFIG_DIR/cmdcode.key"
            say "Chave salva em $CONFIG_DIR/cmdcode.key (fora do dotfiles)."
        else
            say "Nenhuma chave informada; o atalho Super+Space seguirá sem correção até você preencher esse arquivo."
        fi
        unset CMDCODE_KEY
    else
        say "Terminal não interativo: cmdcode.key ficou vazio; preencha-o depois para ativar a correção."
    fi
fi

# ---------------------------------------------------------------------------
# Modelo de transcrição (Parakeet v3, multi-idioma) e serviço systemd
# ---------------------------------------------------------------------------
export PATH="$BIN_DIR:$PATH"
say "Baixando/verificando o modelo ${MODEL} (multi-idioma PT/EN, CPU)..."
"$BIN_DIR/hyprwhspr" model download

say "Configurando o serviço systemd de usuário..."
"$BIN_DIR/hyprwhspr" systemd install

mkdir -p "$HOME/.config/systemd/user/hyprwhspr.service.d"
cat > "$HOME/.config/systemd/user/hyprwhspr.service.d/path.conf" <<'EOF'
[Service]
Environment=PATH=%h/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
EOF
systemctl --user daemon-reload
systemctl --user restart hyprwhspr.service

say "Instalação concluída."
if [ ! -s "$CONFIG_DIR/cmdcode.key" ]; then
    say "A chave do CommandCode NÃO está no dotfiles."
    say "Salve a sua chave em: $CONFIG_DIR/cmdcode.key (já criado com permissão 600)"
    say "Sem a chave, o atalho Super+Space cola o texto bruto; Super+Shift+Space continua funcionando."
fi
say "Atalhos (via stow do pacote hypr): Super+Space = com correção, Super+Shift+Space = sem correção."
say "Aplique os binds com 'hyprctl reload' se ainda não estiverem ativos."
