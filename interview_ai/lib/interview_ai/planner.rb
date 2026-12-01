# frozen_string_literal: true

module InterviewAI
  # 面试编排器（纯函数式决策：给定状态 -> 下一步动作）
  #
  # 动作类型：
  #   {type: :finish}                        面试结束（全部覆盖 / 轮次用尽 / 无人可问）
  #   {type: :ask, competency_id:, angle:}   针对某能力项提问，angle 为追问角度或 "open"
  #
  # 追问角度（对应"空泛时换个角度切入而不是重复原问题"）：
  #   context            补背景      responsibility     补个人职责
  #   behavior_detail    补行动细节  outcome_data       补量化结果
  #   second_example     换第二个事例 depth_probe        深度反思/边界
  class Planner
    ANGLE_ORDER = %w[context responsibility behavior_detail outcome_data
                     second_example depth_probe].freeze

    # 缺失的 STAR 要素 -> 优先追问角度
    STAR_TO_ANGLE = {
      "context" => "context",
      "task" => "responsibility",
      "action" => "behavior_detail",
      "result" => "outcome_data"
    }.freeze

    Result = Struct.new(:type, :competency_id, :angle, :reason, keyword_init: true)

    def self.next_move(state)
      new(state).next_move
    end

    def initialize(state)
      @state = state
    end

    def next_move
      return finish("轮次上限已用完") if @state.remaining_turns <= 0

      all_covered = @state.competency_states.all? { |c| c.status == "covered" }
      return finish("全部能力项证据已充分") if all_covered

      # 末段预算保护：剩余轮次 <= 未开始的能力项数时，进入覆盖率优先模式，
      # 每个从未问过的能力项至少保 1 轮
      if coverage_pressure?
        target = @state.never_started.first
        return ask(target.id, "open", "覆盖率优先：剩余 #{@state.remaining_turns} 轮，" \
                                       "尚有 #{@state.never_started.size} 个能力项未覆盖") if target
      end

      target = pick_target
      return finish("所有可问能力项均已问满轮数但证据仍不足，转入评分") unless target

      angle = pick_angle(target)
      ask(target.id, angle, angle == "open" ? "首次进入该能力项" : "针对证据缺口换角度追问")
    end

    private

    def coverage_pressure?
      @state.remaining_turns <= @state.never_started.size && !@state.never_started.empty?
    end

    # 选择下一个考察对象：
    # 1) 当前能力项未覆盖且还能问 -> 继续深挖（保证"问到有足够证据才换下一个"）
    # 2) 预算充足时优先收尾已在进行中的能力项
    # 3) 否则按配置顺序选第一个可问的能力项
    def pick_target
      cur = current_active
      return cur if cur

      in_progress = @state.competency_states.find do |c|
        c.status == "in_progress" && askable?(c)
      end
      return in_progress if in_progress

      @state.competency_states.find { |c| c.status != "covered" && askable?(c) }
    end

    def current_active
      return nil unless @state.current_competency_id

      c = @state.competency(@state.current_competency_id)
      return nil unless c && c.status != "covered" && askable?(c)

      c
    end

    def askable?(comp_state)
      comp_state.questions_asked < @state.profile.max_questions_per_competency &&
        comp_state.status != "exhausted"
    end

    # 选择追问角度：
    # - 首次提问用 open（主问题）
    # - 空泛回答：根据充分性评估缺失的 STAR 要素选角度，排除已用过的角度
    # - STAR 要素已补齐但证据条数不足：要第二个事例
    # - 兜底：按标准角度顺序挑一个没用过的
    def pick_angle(comp_state)
      return "open" if comp_state.questions_asked.zero?

      result = comp_state.sufficiency_result
      missing = result ? result["missing_stars"] : []

      unless missing.empty?
        angle = missing.map { |star| STAR_TO_ANGLE[star] }
                       .find { |a| a && !comp_state.angles_used.include?(a) }
        return angle if angle
      end

      return "second_example" unless comp_state.angles_used.include?("second_example")

      ANGLE_ORDER.find { |a| !comp_state.angles_used.include?(a) } || "depth_probe"
    end

    def ask(id, angle, reason)
      Result.new(type: :ask, competency_id: id, angle: angle, reason: reason)
    end

    def finish(reason)
      Result.new(type: :finish, reason: reason)
    end
  end
end
