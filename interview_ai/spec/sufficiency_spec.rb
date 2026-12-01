# frozen_string_literal: true

require "spec_helper"

RSpec.describe InterviewAI::Sufficiency do
  let(:rules) { { "min_evidence" => 2, "required_stars" => %w[action result] } }

  def ev(summary, stars, duplicate: false)
    e = InterviewAI::Evidence.new(
      competency_id: "c1", summary: summary, star_tags: stars,
      source: "direct", turn: 1
    )
    e.duplicate = duplicate
    e
  end

  it "证据数量与 STAR 要素均满足时判定充分" do
    list = [ev("做了方案设计", %w[action]), ev("上线后指标提升", %w[result])]
    result = described_class.evaluate(list, rules)
    expect(result.sufficient).to eq(true)
    expect(result.reasons).to eq([])
    expect(result.evidence_count).to eq(2)
  end

  it "证据条数不足时给出明确原因" do
    result = described_class.evaluate([ev("单条行动", %w[action result])], rules)
    expect(result.sufficient).to eq(false)
    expect(result.reasons.first).to include("未达到 2 条下限")
  end

  it "缺少必含 STAR 要素时列出缺口" do
    list = [ev("行动一", %w[action]), ev("行动二", %w[action])]
    result = described_class.evaluate(list, rules)
    expect(result.sufficient).to eq(false)
    expect(result.missing_stars).to eq(["result"])
    expect(result.reasons.first).to include("result")
  end

  it "重复证据不计入有效条数" do
    list = [
      ev("有效行动", %w[action]),
      ev("重复内容", %w[result], duplicate: true)
    ]
    result = described_class.evaluate(list, rules)
    expect(result.sufficient).to eq(false)
    expect(result.evidence_count).to eq(1)
  end

  it "规则缺省时使用默认值（2 条 + action/result）" do
    result = described_class.evaluate([], nil)
    expect(result.sufficient).to eq(false)
    expect(result.missing_stars).to match_array(%w[action result])
  end
end
