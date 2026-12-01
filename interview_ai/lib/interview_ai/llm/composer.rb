# frozen_string_literal: true

module InterviewAI
  module LLM
    # 问题生成器：把 Planner 的确定性决策（问哪个能力项、什么角度）转成自然语言
    #
    # 注意：问什么、什么时候问、换什么角度由 Ruby 侧 Planner 决定，
    # LLM 只负责措辞，并被要求不得重复已问过的角度与问题。
    class Composer
      TOOL_NAME = "compose_question".freeze

      # 各角度的通用兜底模板（LLM 不可用时保证流程不中断）
      FALLBACK_TEMPLATES = {
        "open" => "请结合一个具体的真实经历，谈谈你在「%<name>s」方面的表现。",
        "context" => "能不能先把这件事的背景和当时面临的情况讲具体一些？",
        "responsibility" => "在这件事里，你个人承担的职责和目标具体是什么？",
        "behavior_detail" => "请展开讲讲你当时具体做了什么、是怎么一步步处理的？",
        "outcome_data" => "这件事最后的结果是什么？尽量给出可以量化的数据或实际影响。",
        "second_example" => "能不能再举一个不同场景的例子，说明这个能力是可复用的？",
        "depth_probe" => "如果重新来一次，你会在哪个环节做不同的选择？为什么？"
      }.freeze

      def initialize(client)
        @client = client
      end

      # 返回 { "question" => "..." }
      def compose(state, competency_id, angle)
        @client.complete(
          messages: [{ "role" => "user", "content" => prompt(state, competency_id, angle) }],
          tools: [tool_def],
          tool_name: TOOL_NAME
        )
      rescue Client::LLMError => e
        { "question" => fallback_question(state, competency_id, angle),
          "_degraded" => true, "_error" => e.message }
      end

      # 不依赖 LLM 的兜底问题（也供 FakeClient / 单元测试复用）
      def fallback_question(state, competency_id, angle)
        comp = state.definition(competency_id)
        configured = comp && comp["probe_questions"] && comp["probe_questions"][angle]
        return configured if configured

        template = FALLBACK_TEMPLATES[angle] || FALLBACK_TEMPLATES["open"]
        format(template, name: comp ? comp["name"] : competency_id)
      end

      private

      def prompt(state, competency_id, angle)
        comp = state.definition(competency_id)
        comp_state = state.competency(competency_id)
        <<~PROMPT
          你是资深结构化面试官。请根据下面的决策信息，产出一句中文面试问题。

          # 目标能力项
          #{comp['name']}（#{comp['id']}）：#{comp['definition']}

          # 本轮提问角度
          #{angle}（open=该能力项的主问题；其余为针对证据缺口的追问角度）

          # 已问过的角度（禁止再用同样的角度和措辞）
          #{(comp_state.angles_used + [angle]).uniq.join('、')}

          # 已有证据摘要（追问时要针对其中的信息缺口，不要重复问已知内容）
          #{summarize_evidence(state, competency_id)}

          # 要求
          1. 一句话、口语化、中文，只输出问题本身，不要寒暄和前缀。
          2. 必须明确要求候选人给出"具体经历/具体动作/具体数据"，避免可以用空话回答的问法。
          3. 角度为 open 时使用该能力项最典型的行为面试问法；其余角度按角度含义追问。
        PROMPT
      end

      def summarize_evidence(state, competency_id)
        list = state.evidence_for(competency_id)
        return "（暂无）" if list.empty?

        list.map { |e| "- #{e.summary}（STAR: #{e.star_tags.join('/')}）" }.join("\n")
      end

      def tool_def
        {
          "name" => TOOL_NAME,
          "description" => "根据能力项与追问角度生成一句结构化面试问题",
          "input_schema" => {
            "type" => "object",
            "properties" => {
              "question" => { "type" => "string", "description" => "一句中文面试问题" }
            },
            "required" => ["question"]
          }
        }
      end
    end
  end
end
