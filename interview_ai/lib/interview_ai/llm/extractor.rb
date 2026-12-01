# frozen_string_literal: true

module InterviewAI
  module LLM
    # 证据抽取器：把候选人的一段回答解析成结构化证据
    #
    # 关键职责（对应需求）：
    # 1. 把回答中的经历按能力项归类——包括候选人"主动提及"的题外话经历，
    #    归入最匹配的能力项并标 source=volunteered，避免之后对同一经历重复提问
    # 2. 标记每条证据覆盖的 STAR 要素，供充分性引擎判定
    # 3. 标记整段回答是否空泛（vague），供 Planner 换角度追问
    # 4. 无法匹配任何能力项的内容标 competency_id=null，由服务层走跑题处理
    class Extractor
      TOOL_NAME = "extract_evidence".freeze

      def initialize(client)
        @client = client
      end

      # 返回 Hash:
      # {
      #   "vague": true/false,
      #   "overall_summary": "...",
      #   "evidence": [
      #     {"competency_id":"...","summary":"...","star_tags":["action","result"],
      #      "source":"direct|volunteered","relevance_note":"..."}
      #   ]
      # }
      def extract(state, answer)
        @client.complete(
          messages: [{ "role" => "user", "content" => prompt(state, answer) }],
          tools: [tool_def],
          tool_name: TOOL_NAME
        )
      end

      private

      def prompt(state, answer)
        <<~PROMPT
          你是结构化面试的证据分析引擎。下面是岗位的能力项定义、面试进展，以及候选人的一段回答。
          请只做客观抽取，不要替候选人美化或脑补。

          # 岗位能力项（id => 名称：定义）
          #{competency_catalog(state)}

          # 当前正在考察的能力项
          #{state.current_competency_id || '（尚未开始）'}

          # 已记录的证据摘要（用于去重，高度重复的内容不要再产出新证据）
          #{existing_evidence(state)}

          # 候选人回答
          #{answer}

          # 抽取规则
          1. 每一段可独立成立的真实经历产出一条 evidence，summary 用一句话保留关键事实（含数字/技术名词/冲突点）。
          2. competency_id 必须取自上面的能力项 id；确实无关的内容填 null。
          3. 候选人主动谈到、但并非当前考察能力项的经历，也要归到最匹配的能力项，
             source 填 volunteered；直接回答当前能力项的填 direct。
          4. star_tags 从 ["context","task","action","result"] 中按实际内容选取，
             没有明确个人行动不要标 action，没有实际结果不要标 result。
          5. 如果回答只有自我评价、口号、概括，没有可核查事实，vague 填 true 且 evidence 可为空数组。
          6. 与"已记录证据"表达同一经历且没有新信息的条目不要输出。
        PROMPT
      end

      def competency_catalog(state)
        state.profile.competencies.map do |c|
          "- #{c['id']}（#{c['name']}）：#{c['definition']}"
        end.join("\n")
      end

      def existing_evidence(state)
        return "（暂无）" if state.evidence.empty?

        state.evidence.map { |e| "- [#{e.competency_id}] #{e.summary}" }.join("\n")
      end

      def tool_def
        {
          "name" => TOOL_NAME,
          "description" => "从候选人回答中抽取结构化行为证据并归类到能力项",
          "input_schema" => {
            "type" => "object",
            "properties" => {
              "vague" => { "type" => "boolean",
                           "description" => "回答是否空泛：缺少可核查的具体事例与细节" },
              "overall_summary" => { "type" => "string",
                                     "description" => "对整段回答的一句话客观概括" },
              "evidence" => {
                "type" => "array",
                "items" => {
                  "type" => "object",
                  "properties" => {
                    "competency_id" => {
                      "type" => %w[string null],
                      "description" => "能力项 id，必须来自岗位定义；无关内容填 null"
                    },
                    "summary" => { "type" => "string" },
                    "star_tags" => {
                      "type" => "array",
                      "items" => { "type" => "string",
                                   "enum" => %w[context task action result] }
                    },
                    "source" => { "type" => "string", "enum" => %w[direct volunteered] },
                    "relevance_note" => { "type" => "string",
                                          "description" => "归入该能力项的理由" }
                  },
                  "required" => %w[competency_id summary star_tags source]
                }
              }
            },
            "required" => %w[vague evidence]
          }
        }
      end
    end
  end
end
