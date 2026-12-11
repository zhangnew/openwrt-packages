<div align="center">
<h1 align="center">openwrt-packages</h1>
<img src="https://img.shields.io/github/issues/zhangnew/openwrt-packages?color=green">
<img src="https://img.shields.io/github/stars/zhangnew/openwrt-packages?color=yellow">
<img src="https://img.shields.io/github/forks/zhangnew/openwrt-packages?color=orange">
<img src="https://img.shields.io/github/license/zhangnew/openwrt-packages?color=ff69b4">
<img src="https://img.shields.io/github/languages/code-size/zhangnew/openwrt-packages?color=blueviolet">
</div>

常用 OpenWrt / ImmortalWrt 软件包源码合集，每日自动增量同步上游更新，并提供基于 ImmortalWrt 官方 SDK 编译的 `qualcommax/ipq60xx` `.apk` 静态软件源。

---

## 一、构建固件时如何使用（作为 Feed）

在 OpenWrt / ImmortalWrt 源码根目录的 `feeds.conf.default` 中追加本仓库：

```bash
sed -i '$a src-git zpackage https://github.com/zhangnew/openwrt-packages' feeds.conf.default
./scripts/feeds update -a
./scripts/feeds install -a
```

如果遇到与源码树内置或官方 feeds 同名冲突的插件，可在 `feeds install` 前按需删除冲突目录（例如）：

```bash
rm -rf feeds/zpackage/{base-files,dnsmasq,firewall*,fullconenat,libnftnl,nftables,ppp,opkg,ucl,upx,vsftpd*,miniupnpd-iptables,wireless-regdb}
```

---

## 二、平时在路由器安装 `.apk` 如何使用

本仓库通过 GitHub Actions 按需编译 `.apk` 软件包并发布静态 APK 软件源：

- **静态源首页（含软件包列表、大小、构建时间与 SHA256）**：https://openwrt-packages.zhangnew.com/
- **APK 索引地址**：`https://openwrt-packages.zhangnew.com/qualcommax/ipq60xx/packages.adb`
- **GitHub Release**：https://github.com/zhangnew/openwrt-packages/releases/tag/apk-packages-arm64

### 1. 路由器端配置（首次执行一次）

```sh
# 导入软件源签名公钥
curl -fsSL https://openwrt-packages.zhangnew.com/keys/zhangnew-openwrt-packages.pem \
  -o /etc/apk/keys/zhangnew-openwrt-packages.pem

# 添加静态软件源
echo "https://openwrt-packages.zhangnew.com/qualcommax/ipq60xx/packages.adb" \
  > /etc/apk/repositories.d/custom.list
```

### 2. 安装或更新软件包

```sh
apk update
apk add <包名>        # 例如：apk add coremark luci-app-poweroff luci-i18n-poweroff-zh-cn
apk upgrade           # 升级已安装的软件包
```

### 3. 手动触发编译指定 `.apk`

1. 进入仓库 **Actions → 编译并发布 APK 软件包**（`.github/workflows/Build-APK-Packages.yml`）。
2. 点击 **Run workflow**，填写需要编译的软件包目录名（逗号分隔，例如 `coremark,luci-app-poweroff`；填 `all` 编译全部）。
3. 构建完成后会自动更新 `apk-packages-arm64` Release，并增量合入 https://openwrt-packages.zhangnew.com/ 的 `packages.adb` 索引。

---

## 三、项目结构与 Workflows

- 上游同步：[Sync-Packages.yml](.github/workflows/Sync-Packages.yml) / [sync-packages.sh](.github/scripts/sync-packages.sh)
- APK 构建与静态源发布：[Build-APK-Packages.yml](.github/workflows/Build-APK-Packages.yml)
- CI 历史清理：[Cleanup-CI-History.yml](.github/workflows/Cleanup-CI-History.yml)

---

## 四、致谢

- 感谢 [VIKINGYFY/packages](https://github.com/VIKINGYFY/packages) 提供的 APK SDK 编译与 Release 发布工作流参考！
- 感谢 [kenzok8/small-package](https://github.com/kenzok8/small-package) 以及所有上游软件包仓库开发者！
