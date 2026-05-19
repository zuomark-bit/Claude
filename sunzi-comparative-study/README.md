# sunzi-comparative-study · 孙子兵法对比研究

> 五类人物 × 三种产出形态 → 公众号文章 + 视频脚本

---

## 5min Quick Start

冷启动一个新 session，依序做这 5 件事：

1. **看章程** → [`decisions/charter/2026-05-19_charter.md`](decisions/charter/2026-05-19_charter.md)
   知道项目要去哪、不去哪。
2. **看操作面板** → 本 README 下方
   知道现在在哪一阶段、有什么阻塞、下一步抓什么。
3. **看最新 CKPT** → [`decisions/checkpoints/`](decisions/checkpoints/) 中编号最大者
   知道上一个 session 留下了什么、下一步做什么。
4. **看产出** → [`outputs/`](outputs/)
   已生成的文章与脚本。
5. **遵守 Harness 协议** → 本 README §Harness
   规范上下文交接与决策留痕。

---

## 操作面板

| 维度 | 当前状态 |
|---|---|
| 阶段 | ① 五类清单（待章程确认后启动） |
| 最新 CKPT | `CKPT-001`（章程确认，待用户拍板） |
| 阻塞 | 章程未确认 |
| 待决（高） | 商业转译三层判据 / 东方对照「同源」边界 |
| 待决（中） | 注释学锚点收敛 / 视频平台与时长 |
| 下一步 | 用户确认章程 → 起草「同层对比（战争哲学）」5-10 人清单 |
| 并行 subagent | 0（阶段④前不启动） |

### 五类进度
- [ ] ① 同层对比（战争哲学）
- [ ] ② 跨域映射（政治治理）
- [ ] ③ 商业转译（思维同构 / 直接转译 / 补全派 三层叠加）
- [ ] ④ 东方对照（同源异流）
- [ ] ⑤ 解读注释（千年注释学 + 现代研究）

### 三种产出形态进度
- [ ] 清单
- [ ] 矩阵
- [ ] 议题辨析
- [ ] （延伸）视频脚本

---

## 目录结构

```
sunzi-comparative-study/
├── README.md                        # 本文件（入口 + 操作面板 + Harness 协议）
├── decisions/
│   ├── charter/                     # 章程（项目宪法）
│   └── checkpoints/                 # CKPT-NNN 阶段性检查点
├── sources/                         # 原典 / 注释 / 现代研究 摘抄
├── people/                          # 五类人物档案（每类一文件）
├── matrix/                          # 命题 × 人物 对比矩阵
├── debates/                         # 议题辨析（对话剧本）
└── outputs/
    ├── articles/                    # 公众号文稿
    └── scripts/                     # 视频脚本（分镜 + 字幕）
```

---

## Harness 协议（collab-protocol §十一）

> 用于规范单人 + AI 协作中的「上下文交接」与「决策可追溯」。
> 注：原 collab-protocol 文档暂不在本仓库，本节是按 Harness 通用语义起草的初版，待与原文对齐后定稿。

### A. Session 启动
1. AI 先读本 README 操作面板 → 锁定现状
2. AI 再读 `decisions/checkpoints/` 最新一个 CKPT → 锁定上次终点
3. AI 复述「我理解你现在要做 X，因为 Y，下一步是 Z」→ 用户确认或纠偏
4. 通过后进入正题

### B. Step 结束
- 输出 `CKPT-NNN`，必含四节：
  - **本步结论**：做完了什么
  - **下一步抓手**：下一个 session 第一动作
  - **待决问题**：本步留下的问号
  - **上下文摘要**：供冷启动复述用的最小信息
- CKPT 既给下一个 session 看，也给未来的自己看。

### C. 决策落地
- 影响范围 > 单步 → 进 `decisions/`（章程修订 / 阶段判据 / 协议变更）
- 单步内的小决定 → 写在 CKPT 内
- 未决问题持续累积 → 在 README「待决」列展示，按高/中/低分级

### D. subagent 启用
- 仅在阶段④「议题辨析」对**独立议题**启用
- subagent 必须收到四件套：议题原文 / 对照人物 / 立场要求 / 产出格式
- subagent 回流后由主控判读后入档，**禁止直接落 `outputs/`**
- 并行 subagent 数量在 README 操作面板可见

---

## 索引
- 章程：[`decisions/charter/2026-05-19_charter.md`](decisions/charter/2026-05-19_charter.md)
- 检查点：[`decisions/checkpoints/`](decisions/checkpoints/)

---

> 「章程是项目的宪法。CKPT 是项目的日记。README 是项目的仪表盘。」
