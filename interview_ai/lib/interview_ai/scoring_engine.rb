# frozen_string_literal: true

module InterviewAI
  # 评分聚合引擎：把 LLM 的逐维度打分折算为 5 分制、应用证据不足封顶、生成报告
  # 全部为确定性计算，保证同一份状态产出同一份报告
  class ScoringEngine
    EVIDENCE_CAP = 2.5 # 未达证据充分性标准的能力项，5 分制总分硬上限

    def self.build_report(state, raw_scores)
      new(state, raw_scores).build
    end

    def initialize(state, raw_scores)
      @state = state
      @raw_scores = raw_scores # { competency_id => Scorer 输出 Hash }
    end

    def build
      competency_reports = @state.profile.competencies.map do |comp|
        build_competency(comp)
      end

      overall = weighted_overall(competency_reports)

      {
        "session_id" => @state.session_id,
        "profile_id" => @state.profile.id,
        "turns_used" => @state.turns_used,
        "max_turns" => @state.max_turns,
        "overall_score" => round1(overall),
        "recommendation" => recommendation_band(overall),
        "evidence_warnings" => collect_warnings,
        "competencies" => competency_reports
      }
    end

    private

    def build_competency(comp)
      id = comp["id"]
      comp_state = @state.competency(id)
      dimensions = @state.profile.dimensions_for(id)
      raw = @raw_scores[id] || {}
      dim_scores = sanitize_dimension_scores(raw["dimension_scores"], dimensions)

      # 维度均分(0-2) -> 5 分制
      weighted_sum = dimensions.sum do |d|
        dim_scores[d["id"]].to_f * d["weight"].to_f
      end
      max_weighted = dimensions.sum { |d| 2 * d["weight"].to_f }
      score_on_five = weighted_sum / max_weighted * 5.0

      capped = false
      unless comp_state.status == "covered"
        if score_on_five > EVIDENCE_CAP
          score_on_five = EVIDENCE_CAP
          capped = true
        end
      end

      {
        "competency_id" => id,
        "name" => comp["name"],
        "weight" => comp["weight"],
        "status" => comp_state.status,
        "score" => round2(score_on_five),
        "evidence_count" => @state.evidence_for(id).size,
        "capped_by_evidence" => capped,
        "dimension_scores" => dim_scores,
        "dimensions_detail" => dimensions.map do |d|
          { "id" => d["id"], "name" => d["name"], "weight" => d["weight"],
            "score" => dim_scores[d["id"]] }
        end,
        "strengths" => raw["strengths"] || "",
        "concerns" => raw["concerns"] || "",
        "rationale" => raw["rationale"] || "",
        "heuristic" => raw["_heuristic"] == true
      }
    end

    # 校验 LLM 返回的维度分：缺维度 / 越界值一律归零并记录，防止脏分进入加权
    def sanitize_dimension_scores(scores, dimensions)
      scores = scores || {}
      dimensions.each_with_object({}) do |d, h|
        v = scores[d["id"]]
        h[d["id"]] = [0, 1, 2].include?(v) ? v : 0
      end
    end

    def weighted_overall(reports)
      total_weight = reports.sum { |r| r["weight"].to_f }
      reports.sum { |r| r["score"].to_f * r["weight"].to_f } / total_weight
    end

    def recommendation_band(score)
      band = @state.profile.bands.find { |b| score >= b["min"].to_f }
      band ? band["label"] : "暂不推荐"
    end

    def collect_warnings
      @state.competency_states.reject { |c| c.status == "covered" }.map do |c|
        comp = @state.definition(c.id)
        reasons = c.sufficiency_result ? c.sufficiency_result["reasons"] : []
        {
          "competency_id" => c.id,
          "name" => comp["name"],
          "status" => c.status,
          "reasons" => reasons,
          "message" => "「#{comp['name']}」未达到证据充分标准，评分已封顶 #{EVIDENCE_CAP} 分"
        }
      end
    end

    def round1(v)
      (v * 10).round / 10.0
    end

    def round2(v)
      (v * 100).round / 100.0
    end
  end
end
