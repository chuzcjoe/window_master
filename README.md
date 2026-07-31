# WindowMaster

macOS 菜单栏工具,实现自 Claude Design 设计稿 [Window Stack Manager](https://claude.ai/design/p/51816c13-de32-4e81-99a1-87b05999c2f5?file=Window+Stack+Manager.dc.html):

堆叠时把当前桌面的所有窗口**最小化,桌面清空**,屏幕左上角悬浮一排**迷你缩略图卡片**;点击缩略图展开对应窗口,**同一时刻只展开一个** —— 切换时上一个窗口自动收起。当前展开窗口的卡片带蓝色高亮边框。

## 工作原理

- `CGWindowListCopyWindowInfo` 枚举当前桌面(Space)在目标屏幕上的普通窗口;
- 辅助功能 API(`AXUIElement`)把所有窗口**最小化**(`AXMinimized`),窗口的位置和大小全程不动;
- 缩略图条是一个无边框、**不抢焦点**(nonactivating)的 `NSPanel` + SwiftUI 视图。每张卡片按设计稿绘制:红绿灯圆点标题栏 + 骨架内容 + 右下角真实 app 图标 + 下方 app 名称,悬停有上浮动效,鼠标悬停可看窗口标题;
- 点击卡片:先把上一个展开的窗口最小化,再取消选中窗口的最小化并激活它;再点一次当前高亮的卡片,把它也收起,回到清空状态;
- 如果用户绕过缩略图把某个堆叠窗口调出来(Dock、Cmd-Tab),`AXObserver` 会监听到焦点变化,自动收起上一个,维持"同时只开一个"的约定;
- 恢复时取消所有堆叠窗口的最小化,桌面回到堆叠前的样子;
- 窗口与 AX 元素的对应通过私有 API `_AXUIElementGetWindow` 完成(Rectangle、yabai 等窗口管理器的通用做法);不截取窗口画面,因此**不需要屏幕录制权限**。

## 构建

需要安装完整的 Xcode(CommandLineTools 的 SwiftPM 有清单兼容问题,脚本会自动切换到 Xcode 工具链)。

```bash
./scripts/build_app.sh     # 生成 dist/WindowMaster.app
open dist/WindowMaster.app
```

开发调试:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
./.build/debug/WindowMaster --list   # 打印各屏幕可堆叠的窗口(无需权限,用于调试)
```

## 一次性:创建稳定签名证书(强烈建议先做)

macOS 按**代码签名身份**记住辅助功能授权。临时签名(ad-hoc)的哈希每次构建都变,系统会认成新 app、反复要求重新授权(设置里的勾看着还开着也没用)。创建一个自签名证书后签名身份就固定了,授权只需给一次、以后重建都不失效:

```bash
./scripts/setup_signing.sh   # 生成并信任名为 "WindowMaster Dev" 的自签名代码签名证书
```

过程中会弹一个信任授权对话框(Touch ID / 密码)和一个 codesign 使用私钥的对话框,点允许即可,全程一次。之后 `build_app.sh` 会自动检测并使用这个证书;没有证书时它会退回临时签名。

（脚本用命令行 openssl + `security` 完成,替代了手动在"钥匙串访问 → 证书助理 → 创建证书"里建证书。)

## 首次运行:授权辅助功能

创建好证书并 `./scripts/build_app.sh` 之后,首次启动会弹出系统提示。到 **系统设置 → 隐私与安全性 → 辅助功能** 中勾选 WindowMaster,然后按 ⌥⌘S 即可。用稳定证书签名后,这一步只需做一次,后续重建不会再要求授权。

> 如果换了证书/签名方式后授权状态错乱,先清掉旧记录再授权一次:
> ```bash
> tccutil reset Accessibility com.chuzcjoe.WindowMaster
> open dist/WindowMaster.app
> ```

## 使用

| 操作 | 方式 |
|---|---|
| 调整 Tab 大小 | 菜单栏 → `Tab size` 滑块 |
| 调整 Tab 位置 | 菜单栏 → `Tab location` |
| 纳入窗口管理 | 全局快捷键 **⌥⌘S**,或菜单栏 → `Group windows`,作用于**鼠标所在的屏幕**;已有 Tab 时只追加新窗口,不会恢复或重建现有 Tab |
| 展开窗口 | 点击该屏幕左上角对应的缩略图卡片,上一个展开的窗口自动收起 |
| 收起当前窗口 | 再点一次当前高亮的卡片,回到清空状态 |
| 重命名 / 关闭 / 取消分组 | 在缩略图卡片上两指点按(或右键、Control-click),可重命名 Tab、关闭窗口或取消分组;重命名时留空可恢复应用名,取消分组后该窗口立即恢复且不再受 WindowMaster 控制 |
| 退出 | 菜单栏 → `Exit`(退出前自动恢复所有窗口) |

**多显示器**:每个显示器是一份独立的堆叠 —— 各有自己的缩略图条、各自维持"同时只开一个窗口"的规则,可以同时堆叠、互不影响。把鼠标移到目标屏幕再按 ⌥⌘S 即可。窗口归属按其中心点所在屏幕判断。窗口关闭或应用退出会自动移除对应缩略图;某屏只剩一个窗口时该屏自动结束堆叠并恢复。

## 已知限制

- 缩略图是风格化卡片(app 图标 + 骨架线条),不是窗口实时画面 —— 实时画面需要屏幕录制权限,可作为后续增强;
- 堆叠/恢复时会逐个播放系统的最小化动画,窗口多时有短暂的视觉噪音(可在 系统设置 → 桌面与 Dock 里把最小化效果改为"缩放效果"减轻);
- 窗口非常多时缩略图条可能超出屏幕宽度(未做折行);
- 恢复时不还原窗口原来的前后遮挡顺序。
