# frozen_string_literal: true

require "spec_helper"

RSpec.describe InterviewAI::Planner do
  describe "#next_move" do
    it "首场从第一个能力项的 open 主问题开始" do
      state = fresh_state
      move = described_class.next_move(state)
      expect(move.type).to eq(:ask)
      expect(move.competency_id).to eq("c1")
      expect(move.angle).to eq("open")
    end

    it "当前能力项未覆盖且可问时，继续深挖同一能力项（证据够了才换下一个）" do
      state = fresh_state
      state.current_competency_id = "c1"
      c1 = state.competency("c1")
      c1.status = "in_progress"
      c1.questions_asked = 1
      c1.angles_used = ["open"]
      add_evidence(state, "c1", "只讲了背景", %w[context])

      move = described_class.next_move(state)
      expect(move.competency_id).to eq("c1")
      expect(move.angle).not_to eq("open")
    end

    it "当前能力项 covered 后，切到下一个未开始的能力项" do
      state = fresh_state
      cover(state, "c1")
      state.current_competency_id = nil

      move = described_class.next_move(state)
      expect(move.competency_id).to eq("c2")
      expect(move.angle).to eq("open")
    end

    it "空泛回答后依据缺失 STAR 要素换角度，且绝不重复已用角度" do
      state = fresh_state
      state.current_competency_id = "c1"
      c1 = state.competency("c1")
      c1.status = "in_progress"
      c1.questions_asked = 1
      c1.angles_used = ["open"]
      c1.sufficiency_result = {
        "sufficient" => false,
        "missing_stars" => %w[action result],
        "reasons" => [], "evidence_count" => 0
      }

      move = described_class.next_move(state)
      expect(move.competency_id).to eq("c1")
      # 缺 action -> 首选 behavior_detail
      expect(move.angle).to eq("behavior_detail")
      expect(c1.angles_used).not_to include(move.angle)

      # 模拟该角度也用过：下一个候选必须换一个新角度
      c1.angles_used << "behavior_detail"
      move2 = described_class.next_move(state)
      expect(move2.angle).to eq("outcome_data")
      expect(move2.angle).not_to eq(move.angle)
    end

    it "STAR 要素补齐但证据条数不足时，转向 second_example 要第二个事例" do
      state = fresh_state
      state.current_competency_id = "c1"
      c1 = state.competency("c1")
      c1.status = "in_progress"
      c1.questions_asked = 1
      c1.angles_used = ["open"]
      c1.sufficiency_result = {
        "sufficient" => false, "missing_stars" => [],
        "reasons" => ["有效证据仅 1 条"], "evidence_count" => 1
      }

      move = described_class.next_move(state)
      expect(move.angle).to eq("second_example")
    end

    it "末段预算紧张时进入覆盖率优先模式，优先从未开始的能力项发问" do
      profile = build_profile(competency_count: 3, max_turns: 4)
      state = InterviewAI::InterviewState.new(profile: profile)
      state.turns_used = 2 # 剩 2 轮；c1 进行中，c2/c3 未开始
      state.current_competency_id = "c1"
      c1 = state.competency("c1")
      c1.status = "in_progress"
      c1.questions_asked = 1
      c1.angles_used = ["open"]

      move = described_class.next_move(state)
      expect(move.competency_id).to eq("c2")
      expect(move.angle).to eq("open")
      expect(move.reason).to include("覆盖率优先")
    end

    it "exhausted 的能力项被跳过，选择其他可问项" do
      state = fresh_state
      state.current_competency_id = "c1"
      c1 = state.competency("c1")
      c1.status = "exhausted"
      c1.questions_asked = 3

      move = described_class.next_move(state)
      expect(move.competency_id).to eq("c2")
    end

    it "单项问满轮数仍证据不足、其余也全部 exhausted 时结束面试" do
      state = fresh_state
      state.competency_states.each do |c|
        c.status = "exhausted"
        c.questions_asked = 3
      end

      move = described_class.next_move(state)
      expect(move.type).to eq(:finish)
      expect(move.reason).to include("问满轮数")
    end

    it "全部能力项 covered 时结束面试" do
      state = fresh_state
      %w[c1 c2 c3].each { |id| cover(state, id) }

      move = described_class.next_move(state)
      expect(move.type).to eq(:finish)
      expect(move.reason).to include("全部能力项")
    end

    it "轮次用尽时结束面试" do
      state = fresh_state
      state.turns_used = state.max_turns

      move = described_class.next_move(state)
      expect(move.type).to eq(:finish)
      expect(move.reason).to include("轮次上限")
    end
  end
end
