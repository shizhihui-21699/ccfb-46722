# frozen_string_literal: true

module InterviewAI
  # 证据充分性规则引擎（纯 Ruby 确定性逻辑，不调用 LLM）
  # 规则来自岗位配置：
  #   min_evidence    - 去重后的有效证据条数下限
  #   required_stars  - 证据集合必须覆盖的 STAR 要素（默认 action + result）
  class Sufficiency
    Result = Struct.new(:sufficient, :reasons, :missing_stars, :evidence_count)

    def self.evaluate(evidence_list, rules)
      rules = rules || {}
      min = rules["min_evidence"] || 2
      required = rules["required_stars"] || %w[action result]

      valid = evidence_list.reject(&:duplicate)
      covered_stars = valid.flat_map(&:star_tags).uniq
      missing = required - covered_stars

      reasons = []
      reasons << "有效证据仅 #{valid.size} 条，未达到 #{min} 条下限" if valid.size < min
      reasons << "缺少 STAR 要素：#{missing.join('、')}" unless missing.empty?

      Result.new(valid.size >= min && missing.empty?, reasons, missing, valid.size)
    end
  end
end
