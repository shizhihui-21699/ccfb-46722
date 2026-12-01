# frozen_string_literal: true

module InterviewAI
  module LLM
    # 评分器：面试结束后逐能力项基于证据打分
    #
    # 评分标准（BARS 行为锚定，见 config/*.yml 的 default_dimensions）：
    # - 5 个维度，每维度 0-2 分，按权重折算到 5 分制
    # - 证据不足有硬性上限：未达充分性标准的能力项总分不得超过 2.5
    # - LLM 只产出维度分与评语，折算、封顶、推荐结论全部由 Ruby 确定性计算
    class Scorer
      TOOL_NAME = "score_competency".freeze

      def initialize(client)
        @client = client
      end

      # 返回:
      # {
      #   "dimension_scores" => {"specificity" => 2, ...},
      #   "strengths" => "...", "concerns" => "...", "rationale" => "..."
      # }
      def score(state, competency_id)
        @client.complete(
          messages: [{ "role" => "user", "content" => prompt(state, competency_id) }],
          tools: [tool_def(state, competency_id)],
          tool_name: TOOL_NAME
        )
      end

      # LLM 不可用 / 输出非法时的启发式兜底评分（纯规则，保证报告可产出）
      def heuristic_score(state, competency_id)
        comp_state = state.competency(competency_id)
        evidence = state.evidence_for(competency_id)
        star_set = evidence.flat_map(&:star_tags).uniq
        has_action = star_set.include?("action")
        has_result = star_set.include?("result")

        dims = {}
        dims["specificity"] = evidence.size >= 2 ? 2 : (evidence.empty? ? 0 : 1)
        dims["personal_contribution"] = has_action ? (evidence.size >= 2 ? 2 : 1) : 0
        dims["competency_relevance"] = evidence.empty? ? 0 : 1
        dims["result_quality"] = has_result ? (evidence.any? { |e| e.star_tags.include?("result") } ? 1 : 0) : 0
        dims["logic_consistency"] = evidence.size >= 2 ? 1 : 0

        {
          "dimension_scores" => dims,
          "strengths" => evidence.empty? ? "无有效证据" : "基于 #{evidence.size} 条证据的规则化评估",
          "concerns" => comp_state.status == "exhausted" ? "问满轮数仍未达到证据充分标准" : "LLM 评分不可用，使用启发式兜底",
          "rationale" => "本评分由规则引擎兜底生成，建议人工复核",
          "_heuristic" => true
        }
      end

      private

      def prompt(state, competency_id)
        comp = state.definition(competency_id)
        comp_state = state.competency(competency_id)
        <<~PROMPT
          你是严谨的结构化面试评委。只依据下列证据为能力项「#{comp['name']}」（id: #{comp['id']}）打分，
          证据里没有的内容一律视为不具备，禁止脑补。

          # 能力项定义
          #{comp['definition']}

          # 该能力项收集到的证据（#{state.evidence_for(competency_id).size} 条）
          #{evidence_block(state, competency_id)}

          # 证据充分性
          状态：#{comp_state.status}；充分性评估：#{comp_state.sufficiency_result.inspect}

          # 评分维度与行为锚点
          #{dimensions_block(state, competency_id)}

          # 打分规则
          1. 每个维度只能打 0、1、2，对照锚点给分，并在 rationale 中说明对应了哪条证据。
          2. 没有具体证据支撑的维度一律给 0；只有概括性自述最高给 1。
          3. strengths 写证据支撑的强项，concerns 写证据缺口与风险，均引用证据事实。
        PROMPT
      end

      def evidence_block(state, competency_id)
        list = state.evidence_for(competency_id)
        return "（无）" if list.empty?

        list.map.with_index(1) do |e, i|
          "#{i}. [#{e.source}] #{e.summary}（STAR: #{e.star_tags.join('/')}，第#{e.turn}轮）"
        end.join("\n")
      end

      def dimensions_block(state, competency_id)
        state.profile.dimensions_for(competency_id).map do |d|
          anchors = d["anchors"].map { |score, text| "#{score}分：#{text}" }.join("\n  ")
          "- #{d['id']}（#{d['name']}，权重 #{d['weight']}）\n  #{anchors}"
        end.join("\n")
      end

      def tool_def(state, competency_id)
        dim_ids = state.profile.dimensions_for(competency_id).map { |d| d["id"] }
        {
          "name" => TOOL_NAME,
          "description" => "依据行为证据对单个能力项按 BARS 锚点打分",
          "input_schema" => {
            "type" => "object",
            "properties" => {
              "dimension_scores" => {
                "type" => "object",
                "description" => "key 为维度 id，value 只能是 0/1/2",
                "properties" => dim_ids.each_with_object({}) do |id, h|
                  h[id] = { "type" => "integer", "enum" => [0, 1, 2] }
                end
              },
              "strengths" => { "type" => "string" },
              "concerns" => { "type" => "string" },
              "rationale" => { "type" => "string", "description" => "逐维度说明证据依据" }
            },
            "required" => %w[dimension_scores strengths concerns rationale]
          }
        }
      end
    end
  end
end
