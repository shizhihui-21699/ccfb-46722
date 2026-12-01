# frozen_string_literal: true

require "spec_helper"

RSpec.describe InterviewAI::InterviewService do
  describe "#start" do
    it "返回首个能力项的 open 主问题并初始化轮次" do
      service, = scripted_service
      state, payload = service.start(build_profile)

      expect(payload["type"]).to eq("question")
      expect(payload["competency_id"]).to eq("c1")
      expect(payload["angle"]).to eq("open")
      expect(payload["turns_used"]).to eq(0)
      expect(payload["remaining_turns"]).to eq(8)
      expect(state.status).to eq("active")
      expect(state.competency("c1").questions_asked).to eq(1)
      expect(state.competency("c1").angles_used).to eq(["open"])
    end
  end

  describe "#answer" do
    it "证据充分后立即切换到下一个能力项（问到有足够证据才换下一个）" do
      service, = scripted_service(extractions: [rich_extraction("c1")])
      state, first = service.start(build_profile)
      expect(first["competency_id"]).to eq("c1")

      state, payload = service.answer(state, "一段完整的 STAR 回答")
      expect(state.competency("c1").status).to eq("covered")
      expect(payload["competency_id"]).to eq("c2")
      expect(payload["angle"]).to eq("open")
    end

    it "空泛回答时不重复原问题，而是换角度继续追问同一能力项" do
      service, = scripted_service(extractions: [vague_extraction])
      state, _ = service.start(build_profile)

      state, payload = service.answer(state, "我学习能力挺强的")
      expect(payload["competency_id"]).to eq("c1")
      expect(payload["angle"]).not_to eq("open")
      expect(payload["angle"]).to eq("behavior_detail") # 缺 action 的首选角度
      expect(state.competency("c1").vague_count).to eq(1)
      expect(state.competency("c1").angles_used).to eq(%w[open behavior_detail])
    end

    it "候选人主动提及的经历归入对应能力项，达标后跳过该能力项避免重复提问" do
      volunteered = {
        "vague" => false,
        "evidence" => [
          { "competency_id" => "c1", "summary" => "c1的背景-#{rand(100_000)}",
            "star_tags" => %w[context], "source" => "direct" },
          # 主动提及且证据完整，c2 应直接 covered
          { "competency_id" => "c2", "summary" => "主动提及-c2背景任务-#{rand(100_000)}",
            "star_tags" => %w[context task], "source" => "volunteered" },
          { "competency_id" => "c2", "summary" => "主动提及-c2个人行动-#{rand(100_000)}",
            "star_tags" => %w[action], "source" => "volunteered" },
          { "competency_id" => "c2", "summary" => "主动提及-c2量化结果-#{rand(100_000)}",
            "star_tags" => %w[result], "source" => "volunteered" }
        ]
      }
      service, = scripted_service(extractions: [volunteered, rich_extraction("c1")])
      state, _ = service.start(build_profile)

      state, _payload = service.answer(state, "回答 c1 时顺带讲了 c2 的完整经历")
      c2_evidence = state.evidence_for("c2")
      expect(c2_evidence.size).to eq(3)
      expect(c2_evidence.map(&:source).uniq).to eq(["volunteered"])
      expect(state.competency("c2").status).to eq("covered")

      # 补齐 c1 后，下一个问题直接跳到 c3，c2 不再被提问
      state, payload = service.answer(state, "补齐 c1 的行动与结果")
      expect(state.competency("c1").status).to eq("covered")
      expect(payload["competency_id"]).to eq("c3")
    end

    it "同一能力项内的重复经历被标记 duplicate，不计入有效证据" do
      first = {
        "vague" => false,
        "evidence" => [
          { "competency_id" => "c1",
            "summary" => "我主导了订单服务慢查询优化项目并完成上线",
            "star_tags" => %w[action], "source" => "direct" }
        ]
      }
      dup = {
        "vague" => false,
        "evidence" => [
          { "competency_id" => "c1", "summary" => "订单服务慢查询优化",
            "star_tags" => %w[action], "source" => "direct" }
        ]
      }
      service, = scripted_service(extractions: [first, dup])
      state, _ = service.start(build_profile)

      state, _ = service.answer(state, "第一次讲")
      state, _ = service.answer(state, "换个说法又讲了一遍同一件事")

      expect(state.evidence.size).to eq(2)
      expect(state.evidence.last.duplicate).to eq(true)
      expect(state.evidence_for("c1").size).to eq(1)
    end

    it "模型幻觉出的未知能力项 id 与跑题内容被丢弃" do
      extraction = {
        "vague" => false,
        "evidence" => [
          { "competency_id" => "ghost_competency", "summary" => "不存在的能力项",
            "star_tags" => %w[action], "source" => "direct" },
          { "competency_id" => nil, "summary" => "一段和岗位无关的闲聊",
            "star_tags" => %w[context], "source" => "direct" }
        ]
      }
      service, = scripted_service(extractions: [extraction])
      state, _ = service.start(build_profile)

      state, _ = service.answer(state, "跑题回答")
      expect(state.evidence).to eq([])
    end

    it "单项问满轮数仍证据不足时标记 exhausted 并转问其他能力项" do
      profile = build_profile(max_questions: 2, max_turns: 8)
      service, = scripted_service(extractions: [vague_extraction, vague_extraction])
      state, _ = service.start(profile)

      state, _ = service.answer(state, "空话一")
      expect(state.competency("c1").status).to eq("in_progress")
      state, payload = service.answer(state, "空话二")

      expect(state.competency("c1").status).to eq("exhausted")
      expect(payload["competency_id"]).to eq("c2")
    end

    it "总轮数用尽时自动结束并产出评分报告" do
      profile = build_profile(max_questions: 2, max_turns: 2)
      service, = scripted_service(extractions: [vague_extraction, vague_extraction])
      state, _ = service.start(profile)

      state, _ = service.answer(state, "空话一")
      state, payload = service.answer(state, "空话二")

      expect(payload["type"]).to eq("report")
      expect(state.status).to eq("finished")
      expect(payload["report"]["evidence_warnings"]).not_to be_empty
    end

    it "面试结束后再提交回答会报错" do
      service, = scripted_service(extractions: [vague_extraction])
      state, _ = service.start(build_profile(max_turns: 1))
      state, _payload = service.answer(state, "唯一一轮")

      expect { service.answer(state, "再来一轮") }.to raise_error(RuntimeError, /已结束/)
    end
  end

  describe "#finish" do
    it "逐能力项评分并应用证据不足封顶，生成完整报告" do
      service, = scripted_service(
        extractions: [rich_extraction("c1")],
        scores: {
          "c1" => { "dimension_scores" => { "d1" => 2, "d2" => 2 },
                    "strengths" => "s", "concerns" => "c", "rationale" => "r" },
          "c2" => { "dimension_scores" => { "d1" => 2, "d2" => 2 },
                    "strengths" => "s", "concerns" => "c", "rationale" => "r" },
          "c3" => { "dimension_scores" => { "d1" => 2, "d2" => 2 },
                    "strengths" => "s", "concerns" => "c", "rationale" => "r" }
        }
      )
      state, _ = service.start(build_profile)
      state, _ = service.answer(state, "c1 证据充分")
      expect(state.competency("c1").status).to eq("covered")

      state, payload = service.finish(state, "面试官主动结束")
      report = payload["report"]
      expect(report["competencies"].size).to eq(3)

      c1 = report["competencies"].find { |r| r["competency_id"] == "c1" }
      c2 = report["competencies"].find { |r| r["competency_id"] == "c2" }
      expect(c1["score"]).to eq(5.0)
      expect(c1["capped_by_evidence"]).to eq(false)
      expect(c2["score"]).to eq(2.5)
      expect(c2["capped_by_evidence"]).to eq(true)
      expect(report["evidence_warnings"].map { |w| w["competency_id"] })
        .to match_array(%w[c2 c3])
    end

    it "状态可序列化为 JSON 并无损还原" do
      service, = scripted_service(extractions: [rich_extraction("c1")])
      state, _ = service.start(build_profile)
      state, _ = service.answer(state, "完整回答")

      restored = described_class.load(service.dump(state))
      expect(restored.session_id).to eq(state.session_id)
      expect(restored.turns_used).to eq(1)
      expect(restored.competency("c1").status).to eq("covered")
      expect(restored.evidence.size).to eq(state.evidence.size)
      expect(restored.evidence.first.star_tags).to eq(state.evidence.first.star_tags)
      expect(restored.profile.competency_ids).to eq(%w[c1 c2 c3])
    end
  end

  describe "LLM 故障降级" do
    let(:failing_client) do
      Class.new do
        def complete(messages:, tools:, tool_name:)
          raise InterviewAI::LLM::Client::LLMError, "模拟上游故障"
        end
      end.new
    end

    it "问题生成失败时使用配置中的兜底问题，面试不中断" do
      service = InterviewAI::InterviewService.new(failing_client)
      state, payload = service.start(build_profile)
      expect(payload["question"]).to eq("c1主问题")

      state, payload = service.answer(state, "任意回答")
      expect(payload["type"]).to eq("question")
      expect(payload["question"]).not_to be_empty
    end

    it "评分失败时回退启发式评分并在报告中标注" do
      service = InterviewAI::InterviewService.new(failing_client)
      state, _ = service.start(build_profile)
      state, payload = service.finish(state)

      report = payload["report"]
      expect(report["competencies"].all? { |r| r["heuristic"] }).to eq(true)
      expect(report["overall_score"]).to eq(0.0) # 零证据 -> 全维度 0 分
    end
  end
end
