# 公众号排版工具

本地运行的微信公众号排版 + AI 内容生产工具。Markdown 进，可直接粘贴进公众号后台的 HTML 出。

不需要登录微信接口，不需要 AppID —— 生成排版后在预览页复制全文，粘贴到公众号编辑器即可。

## 功能

| 模块 | 说明 |
|---|---|
| 本地排版 | Markdown → 公众号兼容 HTML，多套主题与配色 |
| AI 写一篇 | 一句话 → 完整文章（需要文本模型 API） |
| 仿写策划 | 参考稿链接 → 拆结构 + 列素材清单 → 补素材后写稿 |
| AI 调版 | 用对话改主题样式，支持回滚 |
| 配图建议 | 按文章自动规划头图 / 配图 / 分隔符 |
| 配图工作台 | 勾选建议 → 批量生成 → 上传 → 自动插入 |
| 图片素材 | 上传照片压缩，或生成信息卡 / 封面 |
| API 设置 | 文本模型与图片模型集中在同一页配置 |

## 环境要求

- Windows 10 / 11
- PowerShell 5.1（系统自带）
- Python 3.10+ 与 PyYAML（排版引擎需要）
- OpenSSH 客户端（仅自建图床时需要，Windows 10+ 自带）

```powershell
py -3 -m pip install pyyaml
```

## 快速开始

1. 双击 `启动.vbs`
2. 首次运行先点右上角 **API 设置**，配置文本模型（生图可选）
3. 拖入 `.md` 文件或文件夹，选模版与配色，点「开始排版」
4. 打开预览页 → 点「复制全文」→ 粘贴到公众号后台

## 目录结构

```
启动.vbs            入口（隐藏控制台启动）
启动器.ps1          主窗口
lib.ps1             公共库：DPI、无窗口启动、Markdown 插入、Key 加解密
layout.ps1          排版引擎调用 + 卡片包裹 + 产物命名
ai.ps1              命令行写稿 + 配图建议
ai-writer.ps1       「AI 写一篇」窗口
仿写.ps1            「仿写策划」窗口（分析 / 写稿两段式）
ai-layout.ps1       「AI 调版」窗口
ai-layout-call.ps1  调版模型调用（只返回 diff）
配图工作台.ps1       批量生成与插入
素材.ps1            「图片素材」窗口
API设置.ps1         统一 API 配置
gen-image.ps1       图片生成（配图 / 头图 / 分隔符 / 小装饰）
upload.ps1          图片压缩与上传
make-cards.ps1      本地信息卡绘制
.aws-article/       排版配置与自定义主题
_tools/             排版引擎（第三方，Apache-2.0）
```

## 配置

仓库里只放模板，真实配置请自行复制：

```powershell
Copy-Item ai-config.example.json   ai-config.json
Copy-Item 生图配置.example.json     生图配置.json
Copy-Item 图床配置.example.json     图床配置.json   # 可选
```

然后在软件的「API 设置」页填写。Key 会用 Windows DPAPI 加密后写入，不会以明文保存。

图片模型支持任何 OpenAI 兼容的 `/v1/images/generations` 接口（返回 `b64_json` 或 `url` 都行）。留空则回退到免费的 pollinations flux（有频率限制）。

## 自建图床（可选）

公众号的编辑器在粘贴时会重新抓取图片，所以正文图必须是公网可访问的 HTTPS 地址。如果本机没有图床，可以把 `upload.ps1` 指向自己的服务器：

- Caddy / Nginx 暴露一个 `/img/` 目录
- `图床配置.json` 填写 host、user、私钥路径、远端目录与公网前缀

不配置也能用，只是图片需要手动处理。也可以直接把图片上传到微信素材库后替换链接。

## 安全说明

以下文件被 `.gitignore` 排除，**不会**进入版本库：

- `ai-config.json`、`生图配置.json`、`图床配置.json` —— 含加密 Key 与服务器信息
- `服务器交接*.zip`、`_服务器交接/` —— 含与项目无关的第三方数据
- `AI文章-*/`、`仿写-*/` —— 生成的稿件与图片

## 第三方

`_tools/wechat-article-skills` 为 Apache-2.0 许可的开源项目，其 `LICENSE` 随目录保留。

## 许可

本项目代码可自由修改使用。
