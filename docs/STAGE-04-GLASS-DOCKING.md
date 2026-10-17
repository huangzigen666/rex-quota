# v0.4 · 毛玻璃与停靠

日期：2026-10-14。范围：本地源码、构建与验收；没有 push、安装、自启动或发布。旧 v0.3.app 保留，可直接退出新版并打开旧版回退。

## 交付行为

1. 桌面采用 NSVisualEffectView behindWindow 原生模糊，透明 NSPanel、圆角、细边线。浅色使用 underWindowBackground、加深图形与文字、轻微亮色衬底；深色保留 hudWindow 与原配色。尊重系统减少透明度设置。
2. 拖动标题到左右屏幕边缘，收起为 14×44 pt 小箭头；点击展开，拖离边缘恢复浮动。展开后鼠标离开约 0.7 秒收起；单次点击展开至少给予约 3 秒阅读时间，详情／选项打开时不收起。
3. 左右停靠时，任一有效窗口低于 10% 或人民币余额低于 ¥5 主动展开约 12 秒。同一窗口低值只弹一次；真实恢复后重新跌破阈值才重新提醒。过期、错误、演示、已到重置时间及不合法值不触发。
4. 顶部转换为真实 NSStatusItem 横向图标组（5 服务 + 选项），继承系统菜单栏高度和单色模板颜色。系统管理菜单栏排列位置；不会保证精确停在拖入时的横坐标。向下拖动菜单栏图标恢复桌面。图标来源与简化标记见 ASSETS.md。

## 已运行的检查

- release 构建成功；打包 app 的 plist 与 codesign --verify --deep --strict 检查通过。
- 9 组 Swift 行为检查通过：包含低周额度不被健康 5h 掩盖、10%／¥5 严格边界、过期／重置／错误／演示／非法金额排除、非 CNY 排除、恢复后再提醒、离线后同低值不重复提醒，以及副屏负坐标和物理屏幕边缘。
- 最终打包 app 的 `--verify-widget --demo --state-directory .../evidence/widget-final` 退出码 0，11 项实际 AppKit 检查通过：透明窗口、原生玻璃、左收起、箭头按钮存在及实际 performClick 展开、有效低额度展开、同低值不重复展开、右收起、顶部真实图标组、系统高度／模板颜色、退出顶部模式恢复竖条。数据完全合成，未执行网络采集。
- UI 实际操作已看到左侧 14×44 小箭头并通过鼠标点击展开；实际详情显示 Antigravity 次级周额度低于 10%，所以首次贴边会先主动展开一次。原生浅色截图已目视核对加深的 Claude／Codex／DeepSeek、外环与文字。

## 尚未完成的人工视觉验收

顶部拖动后的 UI 自动化状态读取连续 timeoutReached，刷新连接后仍然超时，已停止该路径；顶部实际鼠标拖入／拖回及与邻近图标的视觉协调仍为 NOT_VERIFIED，不用窗口程序检查替代人工效果确认。进程采样显示主线程在正常 AppKit 事件等待，RSS 约 102 MB、CPU 0.0%；这不能单独证明顶部交互或长期性能合格。双主题在不同壁纸及减少透明度开启时的真实观感、多屏实体拖动仍需用户核对。

停止条件：若实际拖到顶部没有图标组，或浅色仍读不清，维持未完成视觉验收并继续定点修正；不得宣称全场景完成或发行 READY。

## 文件清单

新增：Sources/QuotaCore/Docking.swift、Sources/RexQuota/Docking.swift、Sources/RexQuota/Glass.swift、本文件。

修改：Sources/RexQuota/App.swift、Sources/RexQuota/Rail.swift、Tests/QuotaCoreTests/QuotaTests.swift、scripts/build-app.sh、packaging/Info.plist、README.md、docs/ASSETS.md。删除：无。

## 制作人原则支撑

已读取 REX-PRODUCER-001 v1.0（REXPRODUCER-R1-21SEP2026）。本工具支撑人在真实 AI 制作任务中识别资源余量，保留人的额度标准、真实材料与外观纠错：本次「浅色图标太浅」反馈直接导致原型图形／外环／文字加深。P1 的作者立场未被重排；P2／P4 支撑学习和制作过程中的资源判断；P3 本次为基础工具交互修订，不产生教育四维效果结论；P5 以人的阈值与实际视觉反馈改变实现。编译、模拟额度和原生窗口检查不证明学习效果。
