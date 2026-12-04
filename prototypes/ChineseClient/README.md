# 简体中文 Telegram 客户端设计方案

DAPPWEB LIMITED 拟运营的第三方 iOS 客户端。以当前 Telegram iOS 代码为基础，面向偏好简体中文界面的用户。导航采用「消息｜通讯录｜发现｜我」。

## 打开原型

1. [下载离线原型 ZIP](https://raw.githubusercontent.com/dappweb/Telegram-iOS/design/zh-cn-telegram-prototype/prototypes/ChineseClient/Telegram-UI-Review.zip)。
2. 解压后，用 Chrome、Edge 或 Safari 打开其中的 `Telegram-UI-Review.html`。
3. 桌面端通过右侧「交互路径」进入各场景。手机端从消息页右上角的四格按钮进入。

GitHub 的文件页用于查看和下载源码。直接点开 HTML 或 Raw 可能只显示源码。若浏览器或工作区限制打开本地文件，在本目录启动下方的 HTTP 预览，访问 `/Telegram-UI-Review.html`。原型使用本地示例数据，刷新后保留浏览器内的演示状态。

开发预览可从本目录执行 `python3 -m http.server 4173 --bind 127.0.0.1` 后打开本地端口。修改 HTML、CSS、JavaScript 或示例素材后，运行 `python3 bundle.py` 重新生成单文件和 ZIP。

## 设计与实现分工

| 范围 | 原型里的交互 | 原生开发的依赖 |
|---|---|---|
| 消息与通讯录 | 引用、编辑、回应、定时发送、相册、会话文件夹、联系人、资料库 | Telegram 消息、联系人和聊天文件夹能力 |
| 频道与群组 | 频道订阅、竖滑观看、原帖与讨论、合集、邀请、权限、论坛话题、频道发布 | Telegram 频道、群组及媒体 API。竖滑列表与合集由客户端组织 |
| 账号与安全 | 登录、验证码、两步验证、切换账号、设备管理、秘密聊天和存储设置 | 用户设备通过 Telegram 原生流程认证。真实账号、设备和加密行为需用 iOS 测试账号验证 |
| 故事与通话 | 故事编辑与观看者、来电、视频、群组通话、直播和屏幕分享 | Telegram 原生能力、iOS 系统权限 |
| AI 助理与商家工作台 | 含出处的解读、草稿、指定范围代办、待处理和执行记录。客户接待融入助理的任务与授权 | 个人代办和企业功能使用自有服务。Telegram Business 连接和会话范围由 Telegram 核验。涉及 Telegram 数据的 AI 用途需核对平台条款 |
| 订阅、Mini Apps 与钱包 | Stars 订阅、视频解锁、付费私信、Mini Apps、AI 套餐、TON／USDT 及分账 | Telegram 核验原生资格和 Stars 权益，DAPPWEB 工作台服务核验自有套餐，链上到账和签名由钱包处理。钱包按发行地区决定是否开放 |

## 评审路径

1. 登录示例账号，进入会话并回复、编辑和置顶一条消息。
2. 从「发现」打开视频，进入频道原帖与讨论，再分享到聊天。
3. 在群里创建话题，生成邀请链接，体验入群审批。
4. 从「我 → 我的 AI 助理」配置一项代办，查看待处理结果与执行记录。
5. 在「商家工作台 → AI 客服开通」查看 Telegram 商家资格和自研套餐，再完成客户会话授权。
6. 在「订阅与权益」检查 Stars 和 AI 套餐。试一次 Stars 付费失败及重试，观察内容解锁状态。

## 演示范围

所有登录验证码、会话、AI 回答、机器人回复、通话、加密、支付和链上状态均为本地演示。打开页面即可体验，页面不需要 API 密钥。素材来源见 [assets/SOURCES.md](assets/SOURCES.md)。二维码组件自带 MIT 许可说明。[vendor/qrcode.js](vendor/qrcode.js)
