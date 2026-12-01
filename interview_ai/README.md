# InterviewAI — Ruby 结构化模型面试官

按岗位能力项逐项进行一问一答的结构化面试引擎。**面试编排是确定性的 Ruby 代码，
LLM 只负责三件语言层面的事：证据抽取、问题措辞、维度打分**——轮次预算、换项时机、
追问角度、评分折算全部可测试、可复现，不依赖模型"自觉"。

## 需求对应关系

| 业务难点 | 实现位置 | 机制 |
|---|---|---|
| 证据足够才换下一个能力项 | `sufficiency.rb` + `planner.rb` | 每项配置 `min_evidence` + 必含 STAR 要素，`Sufficiency` 达标后 Planner 才切项 |
| 空泛回答换角度而非重复提问 | `planner.rb#pick_angle` | 抽取器标 `vague`，Planner 按缺失 STAR 映射 6 种追问角度，并排除已用角度 |
| 主动提及的经历自动归属、避免重复问 | `llm/extractor.rb` + `interview_service.rb` | 题外话经历归到最匹配能力项并标 `volunteered`；同项内 bigram-Jaccard 去重 |
| 总轮数上限 + 末段优先未覆盖项 | `planner.rb#coverage_pressure?` | 剩余轮次 ≤ 未开始能力项数时进入覆盖率优先模式，每项至少保 1 轮 |
| 结束后按能力项评分 | `llm/scorer.rb` + `scoring_engine.rb` | BARS 五维度 0-2 分 → 加权折算 5 分制；证据不足硬封顶 2.5 |

## 目录结构

```
interview_ai/
├── config/
│   └── backend_engineer_profile.yml   # 岗位能力模型 + 评分锚点（新增岗位照此加文件）
├── lib/interview_ai/
│   ├── types.rb                       # Evidence / CompetencyState / InterviewState（可序列化）
│   ├── profile.rb                     # YAML 岗位配置加载
│   ├── sufficiency.rb                 # 证据充分性规则引擎（纯 Ruby）
│   ├── planner.rb                     # 面试编排决策（纯 Ruby，核心）
│   ├── scoring_engine.rb              # 评分折算 / 封顶 / 推荐结论（纯 Ruby）
│   ├── interview_service.rb           # 编排服务：抽取→充分性→决策→提问/评分
│   ├── web_app.rb                     # Rack HTTP 接口（内存会话存储，可换 Redis）
│   └── llm/
│       ├── client.rb                  # Anthropic Messages API 客户端（tool_use 强制结构化）
│       ├── extractor.rb               # 调用点 1：回答 → 结构化证据
│       ├── composer.rb                # 调用点 2：决策 → 自然语言问题（含兜底模板）
│       ├── scorer.rb                  # 调用点 3：证据 → 维度分（含启发式兜底）
│       └── fake_client.rb             # 离线脚本化客户端（演示/测试用）
├── bin/demo.rb                        # 离线完整流程演示（无需 API Key）
├── config.ru                          # Rack 启动入口
└── spec/                              # RSpec 39 例
```

## 快速开始

```bash
# 离线演示（FakeClient，零依赖、零费用）
ruby bin/demo.rb

# 跑测试
~/.gem/ruby/2.6.0/bin/rspec

# 启动 HTTP 服务（真实模型）
ANTHROPIC_API_KEY=sk-... rackup -p 9292 config.ru
# 无 Key 联调接口（问题/评分为占位，不产生真实模型调用）
INTERVIEW_AI_OFFLINE=1 rackup -p 9292 config.ru
```

## HTTP 接口

| 方法 | 路径 | 说明 |
|---|---|---|
| POST | `/interviews` | body `{"profile_id":"backend_engineer"}` 创建面试，返回首个问题 |
| POST | `/interviews/:id/answers` | body `{"answer":"..."}` 提交一轮回答，返回下一问或结束报告 |
| POST | `/interviews/:id/finish` | body `{"reason":"..."}` 主动结束并立即评分 |
| GET | `/interviews/:id` | 查询面试状态与完整消息记录 |

每场面试的完整状态以 JSON 落库（`InterviewService#dump` / `.load`），
服务本身无状态；`WebApp::SessionStore` 替换为 Redis/DB 实现即可水平扩展。

## 面试状态机

```
not_started ──首次提问──▶ in_progress ──证据达标──▶ covered   （Planner 切到下一项）
                               │
                               ├──问满 max_questions_per_competency 仍不充分──▶ exhausted（跳过）
                               └──空泛回答──▶ 保持 in_progress，换角度追问（不重复原问题）

整场：active ──全部 covered / 轮次用尽 / 全部 exhausted──▶ finished → 评分报告
```

## 评分标准（BARS 行为锚定等级评价法）

### 1. 五个评分维度（每项 0–2 分，权重可在岗位 YAML 调整）

| 维度 | 权重 | 0 分 | 1 分 | 2 分 |
|---|---|---|---|---|
| STAR完整度与事例具体度 | 0.25 | 无具体事例，只有口号/自我评价 | 有事例但 STAR 明显缺失 | 至少一个完整 STAR，细节可核查 |
| 个人贡献与行为深度 | 0.25 | 只讲"我们"，分不清个人作用 | 有个人动作但缺决策依据 | 说清个人决策、关键动作与取舍理由 |
| 与目标能力项的相关性 | 0.20 | 事例与能力项无关 | 需面试官推断才能建立关联 | 直接命中该能力项典型行为指标 |
| 结果质量与可量化程度 | 0.15 | 无结果或不可证实 | 只有定性结果 | 有量化结果/业务影响且因果清晰 |
| 逻辑一致性与多事例互证 | 0.15 | 前后矛盾、无法自圆其说 | 单事例自洽，缺交叉验证 | 多事例互证，时间线与因果清晰 |

打分铁律（写在 Scorer 的 prompt 里）：**证据里没有的内容一律视为不具备，禁止脑补；
无证据支撑的维度给 0，只有概括性自述最高给 1。**

### 2. 折算公式

```
能力项得分(5分制) = Σ(维度分 × 维度权重) / Σ(2 × 维度权重) × 5
综合得分(5分制)  = Σ(能力项得分 × 能力项权重) / Σ(能力项权重)
```

### 3. 证据不足硬性封顶

能力项未达到充分性标准（默认：≥2 条去重有效证据 且 覆盖 action + result）时，
无论模型维度分多高，**该项总分封顶 2.5/5**，报告中 `capped_by_evidence=true`
并在 `evidence_warnings` 写明缺口（缺哪条 STAR 要素、差几条证据）。
这保证"能说会道但没有事例"的候选人无法靠语言表达拿高分。

### 4. 推荐档位（可在 YAML 的 bands 中配置）

| 综合分 | 结论 |
|---|---|
| ≥ 4.0 | 强烈推荐 |
| 3.5–3.99 | 推荐 |
| 2.5–3.49 | 谨慎评估 |
| < 2.5 | 暂不推荐 |

### 5. 防脏分机制

LLM 返回的维度分经过 `ScoringEngine#sanitize_dimension_scores` 校验：
缺维度、非 0/1/2 的越界值一律归零；LLM 整体不可用时回退到纯规则启发式评分，
报告对应能力项标 `heuristic=true` 提示人工复核。

## 关键设计决策

1. **确定性与模型能力分离**。Planner 不调用 LLM，给定 `InterviewState` 必然产出
   相同决策，全部编排规则都有单测覆盖；模型输出异常（幻觉能力项 id、非法分数、
   重复经历、跑题内容）在服务层被校验和丢弃。
2. **tool_use 强制结构化**。三个 LLM 调用点都用 `tool_choice` 锁定工具和 JSON Schema，
   模型不返回自由文本，下游不需要做正则解析。
3. **故障降级不断流**。问题生成失败用 YAML 中的 `probe_questions`/通用模板兜底；
   证据抽取失败按空泛回答处理；评分失败用启发式规则——任何单点 LLM 故障都不会让面试中断。
4. **新增岗位只加配置**。复制一份 profile YAML，改能力项、权重、追问问题与锚点即可，
   无需改代码；不同能力项可覆盖自己的充分性规则与评分维度。

## 环境要求

- Ruby 2.6+（语法兼容 2.6，未使用 3.x 特性）
- 仅标准库 `net/http`/`json`/`yaml` + `rack`；测试用 `rspec`、`rack-test`
- 真实模型需要 `ANTHROPIC_API_KEY`，可选 `INTERVIEW_AI_MODEL`、`ANTHROPIC_BASE_URL`
