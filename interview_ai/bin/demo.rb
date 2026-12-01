#!/usr/bin/env ruby
# frozen_string_literal: true

# 离线演示：无需 API Key，用脚本化的 FakeClient 跑完整场结构化面试
# 用法：ruby bin/demo.rb
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "interview_ai"
require "json"

PROFILE_PATH = File.expand_path("../config/backend_engineer_profile.yml", __dir__)

# ---- 候选人的脚本化回答（每轮一段） ----------------------------------------
CANDIDATE_ANSWERS = [
  # 第1轮：问题解决（主问题）。回答中"主动提及"了一段跨团队协作经历
  <<~ANSWER,
    上个月订单服务在大促预热时响应时间突然飙升，监控报了 P1。我是当天值班负责人，
    先用链路追踪把故障面缩小到数据库层，发现是连接池被慢查询耗尽。我先做了限流和
    临时扩容止血，然后协调 DBA 和风控的同事并行排查，22 分钟恢复了服务。事后我牵头
    改造了那几条慢查询并加了连接池监控，P99 从 800ms 降到 140ms，之后两个月没再复发。
  ANSWER
  # 第2轮：协作（主问题）
  <<~ANSWER,
    限流方案当时风控团队有顾虑，担心影响支付转化率，双方在会上僵持。我是协调人，
    会后单独找他们负责人了解底线，然后组织了一次对齐会，用历史故障数据量化风险，
    提出先灰度 5% 流量、观察三天再全量的折中方案。最后两边都认可，灰度一周没有
    客诉，全量后转化率没有波动，风控后来还把这个灰度流程沉淀成了团队模板。
  ANSWER
  # 第3轮：技术深度（主问题）
  <<~ANSWER,
    我们的库存服务用 Redis 做扣减，之前出现过超卖。我负责重新设计扣减方案，
    通读了 Redis 单线程模型和 Lua 脚本原子执行的原理，把"查库存+扣减"合并成
    一个 Lua 脚本保证原子性，而不是用之前的分布式锁——锁有超时和脑裂风险。
    上线后压测到每秒 8000 笔没有超卖，扣减接口 P99 降到 20ms，机器成本还降了 30%。
  ANSWER
  # 第4轮：学习能力（主问题）——故意回答得很空泛
  <<~ANSWER,
    我学习能力还挺强的，平时也喜欢看技术文章，新东西上手都挺快的，领导也经常夸我。
  ANSWER
  # 第5轮：学习能力（换角度追问：要求补具体行动细节）
  <<~ANSWER,
    具体说一个。去年团队要上 Rust 重写网关，我之前完全没写过 Rust。我给自己定了
    两周计划：第一周过官方手册和所有权机制，每天写一个小工具练手；第二周对照现有
    Go 网关逐模块移植，用 clippy 和基准测试验证。三周后我独立交付了鉴权模块，
    性能比 Go 版本高 40%，还在团队做了两次 Rust 入门分享，文档现在是新人上手材料。
  ANSWER
  # 第6轮：沟通表达（主问题）
  <<~ANSWER,
    有一次要向业务总监解释为什么网关重构需要两个月、不能压缩。我先把技术语言翻译成
    业务语言：不重构的话高峰期预计有 3 次以上全站卡顿风险，每次按历史数据损失约 20 万。
    我准备了一页纸的方案对比和里程碑，总监质疑时我没有辩解，而是请他说出最担心的点，
    发现他担心的是大促时间窗口，于是我调整为核心链路优先、非核心延后。最后他批准了
    完整排期，项目按里程碑上线，大促零事故。
  ANSWER
]

# ---- FakeClient 的证据抽取脚本（模拟 LLM 的结构化输出） ---------------------
EXTRACTIONS = [
  { # 第1轮：3 条问题解决证据 + 1 条主动提及的协作证据
    "vague" => false,
    "overall_summary" => "完整讲述一次 P1 故障的处理全过程，并主动提及跨团队协调",
    "evidence" => [
      { "competency_id" => "problem_solving",
        "summary" => "大促预热订单服务响应飙升触发P1，候选人作为值班负责人牵头排查",
        "star_tags" => %w[context task], "source" => "direct" },
      { "competency_id" => "problem_solving",
        "summary" => "用链路追踪定位到连接池被慢查询耗尽，先限流扩容止血再改造慢查询",
        "star_tags" => %w[action], "source" => "direct" },
      { "competency_id" => "problem_solving",
        "summary" => "故障22分钟恢复，慢查询改造后P99从800ms降到140ms且两个月未复发",
        "star_tags" => %w[result], "source" => "direct" },
      { "competency_id" => "collaboration",
        "summary" => "排查中主动协调DBA与风控两个团队并行分工、同步信息",
        "star_tags" => %w[action], "source" => "volunteered",
        "relevance_note" => "候选人主动提及的跨团队推动经历" }
    ]
  },
  { # 第2轮：协作证据补齐
    "vague" => false,
    "overall_summary" => "讲述一次与风控团队的分歧处理与灰度折中方案",
    "evidence" => [
      { "competency_id" => "collaboration",
        "summary" => "风控担心限流影响支付转化率，方案评审会上双方僵持",
        "star_tags" => %w[context], "source" => "direct" },
      { "competency_id" => "collaboration",
        "summary" => "单独沟通了解底线后组织对齐会，用故障数据量化风险并提出5%灰度折中方案",
        "star_tags" => %w[action], "source" => "direct" },
      { "competency_id" => "collaboration",
        "summary" => "灰度一周无客诉后全量、转化率无波动，流程被风控沉淀为团队模板",
        "star_tags" => %w[result], "source" => "direct" }
    ]
  },
  { # 第3轮：技术深度
    "vague" => false,
    "overall_summary" => "基于Redis原理用Lua原子脚本重构库存扣减，解决超卖",
    "evidence" => [
      { "competency_id" => "technical_depth",
        "summary" => "库存Redis扣减出现超卖，候选人负责重新设计扣减方案",
        "star_tags" => %w[context task], "source" => "direct" },
      { "competency_id" => "technical_depth",
        "summary" => "依据Redis单线程与Lua原子执行原理，将查库存与扣减合并为Lua脚本，放弃有脑裂风险的分布式锁",
        "star_tags" => %w[action], "source" => "direct" },
      { "competency_id" => "technical_depth",
        "summary" => "压测每秒8000笔无超卖，P99降至20ms，机器成本下降30%",
        "star_tags" => %w[result], "source" => "direct" }
    ]
  },
  { # 第4轮：空泛回答，无证据
    "vague" => true,
    "overall_summary" => "只有自我评价与口号，没有任何具体事例",
    "evidence" => []
  },
  { # 第5轮：学习能力补齐
    "vague" => false,
    "overall_summary" => "零基础两周自学Rust并交付网关鉴权模块，附带团队沉淀",
    "evidence" => [
      { "competency_id" => "learning_agility",
        "summary" => "团队决定用Rust重写网关，候选人此前无Rust经验，自定两周学习计划",
        "star_tags" => %w[context task], "source" => "direct" },
      { "competency_id" => "learning_agility",
        "summary" => "按官方手册攻克所有权机制，每日练手并逐模块对照Go网关移植，用clippy和基准测试验证",
        "star_tags" => %w[action], "source" => "direct" },
      { "competency_id" => "learning_agility",
        "summary" => "三周独立交付鉴权模块且性能提升40%，两次内部分享文档成为新人材料",
        "star_tags" => %w[result], "source" => "direct" }
    ]
  },
  { # 第6轮：沟通表达
    "vague" => false,
    "overall_summary" => "把技术排期翻译为业务风险语言，化解总监质疑并拿到批准确保大促零事故",
    "evidence" => [
      { "competency_id" => "communication",
        "summary" => "需向业务总监解释网关重构两个月排期不可压缩",
        "star_tags" => %w[context task], "source" => "direct" },
      { "competency_id" => "communication",
        "summary" => "将技术风险翻译为每次卡顿约20万损失的业务语言，准备一页纸方案对比，面对质疑先探询对方顾虑",
        "star_tags" => %w[action], "source" => "direct" },
      { "competency_id" => "communication",
        "summary" => "按总监顾虑调整为核心链路优先，拿到完整排期批准，项目按里程碑上线且大促零事故",
        "star_tags" => %w[result], "source" => "direct" }
    ]
  }
]

QUESTIONS = [
  "请讲一个你最近处理过的线上复杂故障或难题，当时的背景是什么？",
  "讲一次你需要跨团队协作才能完成的事，背景是什么？",
  "讲一个你用技术原理解决实际工程问题的场景，当时遇到了什么现象？",
  "讲一个你短期内必须掌握陌生技术的经历，起点是什么水平？",
  "你的学习方法具体是什么？请展开讲讲你每天是怎么学、怎么验证自己学会的？",
  "讲一次你需要把复杂技术问题讲给非技术方听的场景。"
].freeze

SCORES = {
  "problem_solving" => {
    "dimension_scores" => { "specificity" => 2, "personal_contribution" => 2,
                            "competency_relevance" => 2, "result_quality" => 2,
                            "logic_consistency" => 2 },
    "strengths" => "完整STAR事例，根因定位与止血/根治分层清晰，结果有量化数据",
    "concerns" => "单一事例，缺少第二个同类型问题交叉验证",
    "rationale" => "三条证据分别覆盖背景任务、行动与量化结果，各维度均有事实支撑"
  },
  "technical_depth" => {
    "dimension_scores" => { "specificity" => 2, "personal_contribution" => 2,
                            "competency_relevance" => 2, "result_quality" => 2,
                            "logic_consistency" => 1 },
    "strengths" => "能基于Redis单线程/Lua原子性原理做方案选型并解释放弃分布式锁的理由",
    "concerns" => "仅一个技术领域事例，原理掌握的广度待验证",
    "rationale" => "原理-决策-数据链路完整，逻辑一致性因缺少第二事例给1分"
  },
  "collaboration" => {
    "dimension_scores" => { "specificity" => 2, "personal_contribution" => 2,
                            "competency_relevance" => 2, "result_quality" => 1,
                            "logic_consistency" => 1 },
    "strengths" => "主动探询对方底线、用数据对齐、设计灰度折中，推动手段成熟",
    "concerns" => "协作成效以定性为主，缺少跨团队效率类量化指标",
    "rationale" => "行动细节具体且有个人决策，结果维度缺量化给1分"
  },
  "learning_agility" => {
    "dimension_scores" => { "specificity" => 2, "personal_contribution" => 2,
                            "competency_relevance" => 2, "result_quality" => 2,
                            "logic_consistency" => 1 },
    "strengths" => "学习路径可复用（计划-练手-对照移植-基准验证），且产出团队资产",
    "concerns" => "首次回答空泛，经一次追问后才给出完整事例，信息主动呈现度一般",
    "rationale" => "追问后证据完整且有量化成果，逻辑一致性缺第二事例给1分"
  },
  "communication" => {
    "dimension_scores" => { "specificity" => 2, "personal_contribution" => 1,
                            "competency_relevance" => 2, "result_quality" => 2,
                            "logic_consistency" => 1 },
    "strengths" => "能把技术语言翻译为业务风险语言，并通过探询顾虑重构方案",
    "concerns" => "个人在沟通中的独特技巧总结偏少，更多是流程化处理",
    "rationale" => "事例完整、结果明确，个人贡献深度给1分"
  }
}.freeze

# ---- 运行演示 ---------------------------------------------------------------
profile = InterviewAI::Profile.load(PROFILE_PATH)
fake = InterviewAI::LLM::FakeClient.new(
  extractions: EXTRACTIONS, questions: QUESTIONS, scores: SCORES
)
service = InterviewAI::InterviewService.new(fake)

state, payload = service.start(profile)

def line(title = "")
  puts title.empty? ? "-" * 78 : "─" * 78
  puts title
  puts "-" * 78
end

line("开场（#{profile.name}）")
puts payload["question"]
puts

CANDIDATE_ANSWERS.each_with_index do |answer, idx|
  line("第 #{idx + 1} 轮候选人回答")
  puts answer.strip
  puts

  state, payload = service.answer(state, answer)

  line("面试官决策：能力项=#{payload['competency_id'] || '—'} " \
       "角度=#{payload['angle'] || '—'}｜#{payload['move_reason']}")

  progress = state.competency_states.map do |c|
    "#{state.definition(c.id)['name']}:#{c.status}(证据#{c.evidence_ids.size}/问#{c.questions_asked}轮)"
  end
  puts "进展：#{progress.join(' | ')}"
  puts "轮次：#{state.turns_used}/#{state.max_turns}，剩余 #{state.remaining_turns}"
  puts

  if payload["type"] == "report"
    report = payload["report"]
    line("面试结束：#{payload['finish_reason']}")
    puts "总分：#{report['overall_score']} / 5.0　推荐结论：#{report['recommendation']}"
    puts
    puts "分项评分："
    report["competencies"].each do |r|
      cap = r["capped_by_evidence"] ? "（证据不足已封顶2.5）" : ""
      puts "  • #{r['name'].ljust(16)} #{r['score'].to_s.ljust(5)} " \
           "状态=#{r['status']} 证据#{r['evidence_count']}条 #{cap}"
      puts "      优势：#{r['strengths']}"
      puts "      风险：#{r['concerns']}"
    end
    if report["evidence_warnings"].any?
      puts
      puts "证据告警："
      report["evidence_warnings"].each { |w| puts "  ! #{w['message']}：#{w['reasons'].join('；')}" }
    end
    puts
    puts "完整报告 JSON 已输出至 tmp/demo_report.json"
    Dir.mkdir("tmp") unless Dir.exist?("tmp")
    File.write("tmp/demo_report.json", JSON.pretty_generate(report))
    break
  end

  puts "面试官：#{payload['question']}"
  puts
end
