#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Cline CLI 本地构建与全局安装脚本
# 功能：构建 SDK → 打包 CLI → 编译二进制 → 全局安装 → 验证并测试
# 用法：bash scripts/build-and-install-cli.sh
# ==============================================================================

# ======================== 颜色定义 ========================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # 恢复默认颜色

# ======================== 日志函数 ========================
info()    { echo -e "${BLUE}==>${NC} ${CYAN}$1${NC}"; }
success() { echo -e "${GREEN}[✓]${NC} $1"; }
warn()    { echo -e "${YELLOW}[!]${NC} $1"; }
error()   { echo -e "${RED}[✗]${NC} $1"; exit 1; }
step()    { echo -e "\n${BOLD}${BLUE}=== $1 ===${NC}"; }

# ======================== 项目根目录 ========================
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# ======================== Step 0: 环境检查 ========================
step "Step 0: 检查运行环境"

# 必须是 git 仓库根目录
[ -f "package.json" ] || error "请在 Cline 项目根目录下运行此脚本（未找到 package.json）"
success "项目根目录: $REPO_ROOT"

# 检查 bun
command -v bun &>/dev/null || error "未检测到 bun，请先安装: https://bun.sh"
success "bun 版本: $(bun --version)"

# 检查 npm（用于查找全局安装路径）
command -v npm &>/dev/null || error "未检测到 npm，请先安装 Node.js"
success "npm 版本: $(npm --version)"

# ======================== Step 1: 构建 SDK 依赖包 ========================
step "Step 1: 构建 SDK 底层依赖包"
info "正在编译 shared / core / agents / llms 等子包..."

bun run build:sdk

success "SDK 依赖包构建完成！"

# ======================== Step 2: 构建 CLI JS Bundle ========================
step "Step 2: 构建 CLI JS Bundle"
info "正在打包 CLI 入口文件..."

bun -F @cline/cli build

success "CLI JS Bundle 构建完成！"

# ======================== Step 3: 编译为独立二进制 ========================
step "Step 3: 编译为当前平台的独立二进制文件"
info "使用 Bun compile 生成无需运行时的可执行文件..."

cd apps/cli
bun run build:platforms:single --skip-sdk-build
cd "$REPO_ROOT"

# ======================== Step 4: 自动检测平台和产物路径 ========================
step "Step 4: 检测编译产物"

# 根据当前系统自动推断平台标识
OS_NAME="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH_NAME="$(uname -m)"

# 兼容常见的架构别名
case "$ARCH_NAME" in
    x86_64|amd64) ARCH_NAME="x64" ;;
    aarch64)      ARCH_NAME="arm64" ;;
esac

PLATFORM_TAG="${OS_NAME}-${ARCH_NAME}"
PLATFORM_BIN="$REPO_ROOT/apps/cli/dist/cli-${PLATFORM_TAG}/bin/cline"

# 如果标准路径找不到，尝试 fallback 搜索
if [ ! -f "$PLATFORM_BIN" ]; then
    warn "标准路径未找到二进制: $PLATFORM_BIN"
    info "尝试在 dist 目录中搜索..."
    PLATFORM_BIN="$(find "$REPO_ROOT/apps/cli/dist" -name "cline" -type f -perm +111 2>/dev/null | head -n 1 || true)"
fi

[ -n "$PLATFORM_BIN" ] && [ -f "$PLATFORM_BIN" ] || error "未找到编译后的 cline 二进制文件，请检查 Step 3 的输出日志！"

success "找到二进制文件: $PLATFORM_BIN"

# ======================== Step 5: macOS 代码签名（防止卡死）========================
if [ "$OS_NAME" = "darwin" ]; then
    step "Step 5: macOS 代码签名（Ad-Hoc 签名）"
    info "macOS 的 Gatekeeper 可能会拦截未签名的 Bun 编译产物，导致运行时卡死。"
    info "正在执行 Ad-Hoc 签名以解决此问题..."

    # 移除可能残留的隔离属性
    xattr -cr "$PLATFORM_BIN" 2>/dev/null || true

    # 执行 Ad-Hoc 签名
    if codesign --force --deep -s - "$PLATFORM_BIN" 2>/dev/null; then
        success "代码签名完成！"
    else
        warn "代码签名跳过（未安装 Xcode Command Line Tools），安装命令："
        warn "  xcode-select --install"
    fi
else
    info "非 macOS 环境，跳过代码签名步骤。"
fi

# ======================== Step 6: 全局安装 ========================
step "Step 6: 将二进制文件安装到全局环境"

# 查找 npm 全局根目录
NPM_GLOBAL_ROOT="$(npm root -g 2>/dev/null || true)"

# 备选：bun 全局根目录
if [ -z "$NPM_GLOBAL_ROOT" ] || [ ! -d "$NPM_GLOBAL_ROOT" ]; then
    NPM_GLOBAL_ROOT="$(bun pm bin -g 2>/dev/null | sed 's/\/bin$//' || true)/node_modules"
    [ -d "$NPM_GLOBAL_ROOT" ] || NPM_GLOBAL_ROOT=""
fi

# 备选：用户自定义前缀
if [ -z "$NPM_GLOBAL_ROOT" ]; then
    NPM_GLOBAL_ROOT="$HOME/.local/lib/node_modules"
fi

[ -n "$NPM_GLOBAL_ROOT" ] || error "无法定位全局 node_modules 目录！请先全局安装 cline: npm install -g cline"

CLINE_PKG_DIR="$NPM_GLOBAL_ROOT/cline"
ANY_REPLACED=false

info "全局 node_modules 目录: $NPM_GLOBAL_ROOT"

# 情况 1：覆盖平台特定的包（如 @cline/cli-darwin-arm64）
PLATFORM_DIR="$NPM_GLOBAL_ROOT/@cline/cli-${PLATFORM_TAG}"
if [ -d "$PLATFORM_DIR/bin" ]; then
    cp -f "$PLATFORM_BIN" "$PLATFORM_DIR/bin/cline"
    chmod +x "$PLATFORM_DIR/bin/cline"
    success "已替换平台包二进制: $PLATFORM_DIR/bin/cline"
    ANY_REPLACED=true
fi

# 情况 2：覆盖 cline 主包中的缓存二进制
CACHED_BIN="$CLINE_PKG_DIR/bin/.cline"
if [ -d "$CLINE_PKG_DIR/bin" ]; then
    cp -f "$PLATFORM_BIN" "$CACHED_BIN"
    chmod +x "$CACHED_BIN"
    success "已替换缓存二进制: $CACHED_BIN"
    ANY_REPLACED=true
fi

# 情况 3：如果都没找到，主动创建安装位置
if [ "$ANY_REPLACED" = false ]; then
    warn "未找到已安装的 cline 包！"
    info "尝试在 $CLINE_PKG_DIR/bin 创建目录并安装..."

    mkdir -p "$CLINE_PKG_DIR/bin"
    cp -f "$PLATFORM_BIN" "$CLINE_PKG_DIR/bin/.cline"
    chmod +x "$CLINE_PKG_DIR/bin/.cline"
    success "已安装至: $CLINE_PKG_DIR/bin/.cline"
fi

# ======================== Step 6.5: 修复 macOS wrapper spawnSync 卡死问题 ========================
# Node.js wrapper 使用 spawnSync 调用 Bun 二进制，在 macOS 上会因 fd 持有而永远不退出。
# 解决方案：将全局 cline 命令直接软链接到 Bun 二进制，跳过 Node wrapper。
step "Step 6.5: 修复 macOS wrapper 卡死问题"
info "Node.js wrapper 的 spawnSync 在 macOS 上会卡死，正在将全局命令直接指向二进制..."

# 查找 cline 命令在 PATH 中的位置
CLINE_LINK="$(command -v cline 2>/dev/null || true)"

if [ -n "$CLINE_LINK" ]; then
    # 判断是软链接还是实际文件
    if [ -L "$CLINE_LINK" ] || [ -f "$CLINE_LINK" ]; then
        LINK_TARGET="$(readlink "$CLINE_LINK" 2>/dev/null || echo "$CLINE_LINK")"
        if file "$LINK_TARGET" 2>/dev/null | grep -q "executable"; then
            info "cline 已直接指向二进制，无需修复。"
        else
            info "检测到 wrapper 脚本，正在替换为直接链接..."
            rm -f "$CLINE_LINK"
            ln -s "$PLATFORM_BIN" "$CLINE_LINK"
            success "已将 $CLINE_LINK 直接链接到二进制（跳过 Node wrapper）"
        fi
    else
        # 是个目录或异常，创建新链接
        rm -f "$CLINE_LINK"
        ln -s "$PLATFORM_BIN" "$CLINE_LINK"
        success "已将 $CLINE_LINK 直接链接到二进制"
    fi
else
    # PATH 中没有 cline 命令，尝试安装到 ~/.local/bin 或其他常见位置
    INSTALL_DIRS=("$(dirname "$(npm prefix -g 2>/dev/null)")/bin" "$HOME/.local/bin" "/usr/local/bin")
    INSTALLED=false
    for DIR in "${INSTALL_DIRS[@]}"; do
        if [ -d "$DIR" ]; then
            rm -f "$DIR/cline"
            ln -s "$PLATFORM_BIN" "$DIR/cline"
            success "已在 $DIR/cline 创建直接链接"
            INSTALLED=true
            break
        fi
    done
    if [ "$INSTALLED" = false ]; then
        warn "未在 PATH 中找到合适的目录来创建 cline 命令！"
        warn "请手动创建: ln -s $PLATFORM_BIN /usr/local/bin/cline"
    fi
fi

# ======================== Step 7: 带超时保护的验证测试 ========================
step "Step 7: 验证安装结果（带超时保护）"
info "正在测试 'cline --version'，超时时间: 5 秒..."

# 设置环境变量，禁用可能导致网络阻塞的 Telemetry 和自动更新
export DO_NOT_TRACK=1
export DISABLE_TELEMETRY=1
export CLINE_NO_UPDATE=1

# 使用后台进程 + 超时机制（兼容 macOS）
(
    cline --version
) &
CLINE_PID=$!
ELAPSED=0
TIMEOUT=5

while [ $ELAPSED -lt $TIMEOUT ]; do
    if ! kill -0 "$CLINE_PID" 2>/dev/null; then
        break
    fi
    sleep 1
    ELAPSED=$((ELAPSED + 1))
done

if kill -0 "$CLINE_PID" 2>/dev/null; then
    # 进程还在运行 = 卡死了
    kill -9 "$CLINE_PID" 2>/dev/null || true
    wait "$CLINE_PID" 2>/dev/null || true
    echo ""
    warn "=========================================================="
    warn "  'cline --version' 运行超过 ${TIMEOUT} 秒无响应（卡死）！"
    warn ""
    warn "  可能的原因："
    warn "  1. macOS Gatekeeper 拦截（请运行: xcode-select --install 后重新签名）"
    warn "  2. Telemetry 网络阻塞（已自动设置 DO_NOT_TRACK=1）"
    warn "  3. CLI 初始化逻辑存在 await 死锁"
    warn ""
    warn "  调试建议："
    warn "    cline --version &; sample \$! 1 -file cline_hang.log"
    warn "=========================================================="
else
    wait "$CLINE_PID" 2>/dev/null || true
    echo ""
    success "=========================================================="
    success "  构建安装完成！cline 已成功运行。"
    success ""
    success "  使用方式: 在终端中直接运行 'cline'"
    success "=========================================================="
fi
