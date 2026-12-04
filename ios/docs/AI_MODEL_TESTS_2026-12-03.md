# iPad AI 模型实测（2026-12-03）

BaseURL：`https://zenmux.ai/api/v1`，与桌面原版一致；iPad「AI 设置」中允许后续修改。API Key 不在本文件、源代码或报告中记录，开发机与 iPad 使用系统钥匙串。

| 角色 | 默认/可选模型 | 实测结果 |
|---|---|---|
| 文字（初始默认） | `google/gemini-4-neon` | HTTP 200，真实流式返回 Markdown 与 LaTeX；本次首个内容片段约 41.8 秒，2 个内容片段 |
| 文字（下拉可选） | `openai/gpt-6.2-sol` | HTTP 200，真实流式返回 Markdown 与 LaTeX；API 测试首片段约 2.4 秒，34 个内容片段 |
| 生图 | `openai/gpt-image-2.5-flare` | HTTP 200，返回实际 PNG，约 533 KB |
| 判断（当前默认） | `microsoft/microsoft-decision-1.1` | `/systemone` HTTP 200，1.9 秒；正确判断测试矩形超出页面，置信度约 99.98%。已写入默认配置，设置中可修改 |
| 判断（此前测试） | `google/gemini-decision-1` | 当前订阅 Key 调用 `/systemone` 返回 HTTP 404 `model_not_available`；已按用户要求换为 Microsoft 判断模型 |
| PPT 修复 | `openai/gpt-6.2-sol` | HTTP 200，返回 JSON 修复建议；检查框体修复后位于页面内，字号不低于 28px |

## iPad 实际端到端调用

使用 iPad 模拟器中的正式应用容器、URLSession 网络桥接与原版 AI 面板调用 GPT：首片段约 2373ms，31 个增量内容片段；Markdown 加粗与两处 KaTeX 公式均成功渲染。没有用模拟响应代替这次调用。

网络报告与测试图片保留在本机 `ios/build/live-ai/`（构建目录，不提交源码）。

旧的 `typesafe/jev-1.14` 初次测试能返回结构化答案，但一个矩形越界用例回答错误，因此不作为成功的语义验收；用户随后明确将默认判断模型换为上表 Google 模型。客户端不能通过重试或改模型名解除服务商订阅权限限制。

## 可修改性

iPad 原生设置面板包含 BaseURL、文字模型、生图模型、判断模型、PPT 修复模型及安全密码输入。文字模型提供上述两个模型的下拉选择，也允许输入其他模型 ID。默认配置不包含任何硬编码 API Key。
