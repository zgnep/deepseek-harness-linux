# DeepSeek Harness for Linux（社区补丁构建）

本仓库不再保存 DeepSeek Harness 源码。它只保留两类内容：

- `linux/patches/*.patch`：相对官方上游源码的 Linux 桌面构建补丁。
- `.github/workflows/build-linux.yml` 与 `linux/installer/`：同步、构建、发布和安装脚本。

每次发布都由 GitHub Actions 重新检出官方上游，按文件名顺序对干净源码应用全部 patch，再构建 x64 与 arm64 的 AppImage、deb、rpm、tar.gz。当前补丁基线为上游 `dsh-v0.3.0-rc.1`（`0.3.0-rc.1`）。

## 工作方式

工作流 [build-linux.yml](.github/workflows/build-linux.yml) 分为三个阶段：

1. **resolve**：通过 `git ls-remote` 找到最新的 `dsh-v*` 标签并解析到确切 commit；计算全部 patch 的摘要；若该上游 commit、补丁摘要和仓库 commit 已经发布，则跳过重复构建。
2. **build**：在 `ubuntu-24.04` 与 `ubuntu-24.04-arm` 上分别检出该上游 commit，先 `git apply --check` 再应用 patch，读取上游自己的 `packageManager` 启用 pnpm，执行 `pnpm install --frozen-lockfile`，调用带社区参数的上游打包命令。AppImage 会在 Xvfb 下启动并检查 Host 就绪，随后按架构归一更新源并上传 artifact。
3. **release**：合并两个架构产物，校验四种格式各有两个架构版本以及 `stable-linux.yml`、`stable-linux-arm64.yml`，生成合并的 `SHA256SUMS.txt`、`BUILD-INFO.json` 和发布版安装脚本，最后创建或更新 GitHub Release。

触发方式：

- 每 6 小时定时检查一次新的上游标签。
- 手动运行 **Actions → Build Linux desktop from upstream → Run workflow**。可填写 `upstream_tag`（例如 `dsh-v0.3.0-rc.1`，留空取最新）或勾选 `force` 重构建并覆盖同版本 Release。
- `master` / `main` 分支中工作流或 `linux/**` 变更被推送时，会按新的补丁摘要重新构建当前最新上游。
- GitHub 仓库变量 `UPSTREAM_REPOSITORY` 可覆盖上游仓库，默认是 `deepseek-ai/deepseek-harness`。

工作流需要在仓库 **Settings → Actions → General → Workflow permissions** 中允许 `Read and write permissions`，因为发布 job 使用 `GITHUB_TOKEN` 创建 Release。首次使用请在实际仓库手动派发一次，确认 `ubuntu-24.04-arm` runner 可用、Actions 已启用且 Release 权限正确。定时工作流在长期无仓库活动后可能被 GitHub 自动停用，届时手动运行一次即可恢复。

## 当前补丁

- [0001-arm64-build-target.patch](linux/patches/0001-arm64-build-target.patch)：让上游本地打包流程识别 `linux-arm64`，增加 arm64 打包脚本，并保持 Linux 必须在对应原生架构 runner 上构建。
- [0002-community-linux-packages.patch](linux/patches/0002-community-linux-packages.patch)：增加 opt-in 的社区 Linux 构建配置。只有 `DSH_DESKTOP_UNSIGNED=1`、Linux 目标、`DSH_DESKTOP_LINUX_COMMUNITY=1` 同时满足时才启用；生成 AppImage、deb、rpm、tar.gz，并把 AppImage 更新源配置成发布仓库的 `releases/latest/download`。未设置该开关时保持上游原有行为。

更新上游时优先让 workflow 报错。上游文件上下文变化导致 patch 无法应用时，应在本地把对应上游版本检出到临时目录，重新生成 patch，而不是修改工作流绕过。补丁可包含测试和新增模块文件；工作流不会沿用旧 fork 的源码提交历史。

## 发布产物

Release 标签为 `v<上游版本>`，例如 `v0.3.0-rc.1`。同一个 Release 同时包含：

- `deepseek-harness-<version>-linux-<arch>-unsigned.AppImage`、`.deb`、`.rpm`、`.tar.gz`
- 可选的 AppImage `.blockmap`
- `stable-linux.yml`（x64）与 `stable-linux-arm64.yml`（arm64）更新元数据
- `SHA256SUMS.txt`、`BUILD-INFO.json`、`install-linux.sh`

上游版本仍是 rc 时，这个 Release 也会被发布成非 prerelease 的 latest release，这样 `/releases/latest/download/` 安装地址和 AppImage 更新源才能找到它；实际版本始终以 Release 标题和 `BUILD-INFO.json` 为准。产物是未签名社区构建，不包含上游的 Windows/macOS 发布流程。

## 安装与更新

一次安装到 `~/.local`（把地址中的仓库替换成实际发布仓库；工作流生成发布脚本时会自动填入当前仓库）：

```sh
curl -fsSL https://github.com/zgnep/deepseek-harness-linux/releases/latest/download/install-linux.sh | bash
```

脚本只安装当前架构的 AppImage，校验 Release 中的 `SHA256SUMS.txt`，写入桌面入口、版本与哈希记录，并生成 `dsh-update`。常用选项：

```sh
# 查看是否有更新（不安装）
~/.local/bin/dsh-update --check

# 更新；已是最新且本地文件完整时不重复下载
~/.local/bin/dsh-update

# 安装到自定义前缀
curl -fsSL https://github.com/zgnep/deepseek-harness-linux/releases/latest/download/install-linux.sh \
  | bash -s -- --prefix "$HOME/tools/dsh"

# 指定版本或强制重装
curl -fsSL https://github.com/zgnep/deepseek-harness-linux/releases/latest/download/install-linux.sh \
  | bash -s -- --version v0.3.0-rc.1 --force
```

从旧 fork 迁移时，旧 `v0.2.2-rc.1-arm64` 独立 Release 仍可手动下载，但新发布统一使用不带 `-arm64` 后缀的一个 Release 同时托管两个架构。运行一次新版安装脚本即可用上统一更新通道。

## 本地检查

在拥有上游源码的临时检出的仓库运行：

```sh
for patch in /path/to/deepseek-harness-linux/linux/patches/*.patch; do
  git apply --check "$patch"
  git apply "$patch"
done
git diff --check

# 检查补丁新增的社区打包测试（在该上游版本已安装依赖时）
cd apps/desktop
pnpm exec vitest run tests/installer-packaging.spec.ts
```

发布脚本和工作流需要 Linux bash；发布前可在 GitHub Actions 中用 `force` 手动运行验证端到端构建。Windows 本地只用来维护 patch 与脚本，不代替 Linux 打包验证。
