# frozen_string_literal: true

require "spec_helper"

RSpec.describe InterviewAI::ScoringEngine do
  # 两维度等权(0.5/0.5)，每维度 0-2 分：
  # 满分 2+2 -> 5.0；1+1 -> 2.5；0+0 -> 0.0
  def score_payload(d1, d2, extra = {})
    {
      "dimension_scores" => { "d1" => d1, "d2" => d2 },
      "strengths" => "优势", "concerns" => "风险", "rationale" => "依据"
    }.merge(extra)
  end

  it "按维度权重把 0-2 分折算为 5 分制" do
    state = fresh_state
    state.competency_states.each { |c| c.status = "covered" }
    report = described_class.build_report(
      state,
      "c1" => score_payload(2, 2),
      "c2" => score_payload(1, 1),
      "c3" => score_payload(0, 0)
    )
    c1 = report["competencies"].find { |r| r["competency_id"] == "c1" }
    c2 = report["competencies"].find { |r| r["competency_id"] == "c2" }
    c3 = report["competencies"].find { |r| r["competency_id"] == "c3" }
    expect(c1["score"]).to eq(5.0)
    expect(c2["score"]).to eq(2.5)
    expect(c3["score"]).to eq(0.0)
  end

  it "未达证据充分标准的能力项总分硬性封顶 2.5" do
    state = fresh_state
    state.competency("c1").status = "exhausted"
    state.competency("c2").status = "covered"
    state.competency("c3").status = "exhausted"

    report = described_class.build_report(
      state,
      "c1" => score_payload(2, 2), # 折算 5.0，应被压到 2.5
      "c2" => score_payload(2, 2),
      "c3" => score_payload(2, 2)
    )
    c1 = report["competencies"].find { |r| r["competency_id"] == "c1" }
    c2 = report["competencies"].find { |r| r["competency_id"] == "c2" }
    expect(c1["score"]).to eq(2.5)
    expect(c1["capped_by_evidence"]).to eq(true)
    expect(c2["score"]).to eq(5.0)
    expect(c2["capped_by_evidence"]).to eq(false)
  end

  it "LLM 返回越界/缺失的维度分时归零，防止脏分进入加权" do
    state = fresh_state
    state.competency_states.each { |c| c.status = "covered" }
    payload = {
      "dimension_scores" => { "d1" => 9, "d2" => nil },
      "strengths" => "", "concerns" => "", "rationale" => ""
    }
    report = described_class.build_report(state, "c1" => payload)
    c1 = report["competencies"].first
    expect(c1["dimension_scores"]).to eq("d1" => 0, "d2" => 0)
    expect(c1["score"]).to eq(0.0)
  end

  it "按能力项权重计算总分并匹配推荐档位" do
    profile = build_profile(competency_count: 2, weights: [0.7, 0.3])
    state = InterviewAI::InterviewState.new(profile: profile)
    state.competency_states.each { |c| c.status = "covered" }

    report = described_class.build_report(
      state,
      "c1" => score_payload(2, 2), # 5.0
      "c2" => score_payload(1, 1)  # 2.5
    )
    # 5.0*0.7 + 2.5*0.3 = 4.25 -> 4.3（保留一位小数）
    expect(report["overall_score"]).to eq(4.3)
    expect(report["recommendation"]).to eq("强烈推荐")
  end

  it "为每个未覆盖能力项产出证据告警" do
    state = fresh_state
    state.competency("c1").status = "covered"
    state.competency("c2").status = "exhausted"
    state.competency("c2").sufficiency_result = {
      "sufficient" => false, "missing_stars" => %w[result],
      "reasons" => ["缺少 STAR 要素：result"], "evidence_count" => 1
    }

    report = described_class.build_report(
      state,
      "c1" => score_payload(2, 2),
      "c2" => score_payload(1, 1),
      "c3" => score_payload(1, 1)
    )
    warning_ids = report["evidence_warnings"].map { |w| w["competency_id"] }
    expect(warning_ids).to match_array(%w[c2 c3])
    msg = report["evidence_warnings"].find { |w| w["competency_id"] == "c2" }
    expect(msg["message"]).to include("封顶 2.5")
    expect(msg["reasons"]).to include("缺少 STAR 要素：result")
  end
end
