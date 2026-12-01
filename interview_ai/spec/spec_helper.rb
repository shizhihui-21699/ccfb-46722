# frozen_string_literal: true

require "interview_ai"
require "json"

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end
  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end
  config.order = :random
  Kernel.srand config.seed
end

module SpecHelpers
  DIMENSIONS = [
    { "id" => "d1", "name" => "维度一", "weight" => 0.5,
      "anchors" => { 0 => "无", 1 => "中", 2 => "强" } },
    { "id" => "d2", "name" => "维度二", "weight" => 0.5,
      "anchors" => { 0 => "无", 1 => "中", 2 => "强" } }
  ].freeze

  def build_profile(competency_count: 3, max_turns: 8, max_questions: 3,
                    min_evidence: 2, weights: nil)
    comps = (1..competency_count).map do |i|
      {
        "id" => "c#{i}", "name" => "能力#{i}",
        "weight" => weights ? weights[i - 1] : (1.0 / competency_count).round(4),
        "definition" => "能力#{i}的定义",
        "sufficiency" => {
          "min_evidence" => min_evidence,
          "required_stars" => %w[action result]
        },
        "probe_questions" => {
          "open" => "c#{i}主问题", "behavior_detail" => "c#{i}行动细节",
          "outcome_data" => "c#{i}结果数据", "second_example" => "c#{i}第二个例子"
        }
      }
    end
    raw = {
      "id" => "test_job", "name" => "测试岗位",
      "settings" => {
        "max_turns" => max_turns,
        "max_questions_per_competency" => max_questions,
        "sufficiency" => { "min_evidence" => min_evidence,
                           "required_stars" => %w[action result] },
        "bands" => [
          { "min" => 4.0, "label" => "强烈推荐" },
          { "min" => 3.0, "label" => "推荐" },
          { "min" => 0.0, "label" => "暂不推荐" }
        ]
      },
      "default_dimensions" => DIMENSIONS,
      "competencies" => comps
    }
    InterviewAI::Profile.new(raw)
  end

  def fresh_state(profile = nil)
    InterviewAI::InterviewState.new(profile: profile || build_profile)
  end

  def add_evidence(state, competency_id, summary, stars, source = "direct", turn: 1)
    ev = InterviewAI::Evidence.new(
      competency_id: competency_id, summary: summary,
      star_tags: stars, source: source, turn: turn
    )
    state.evidence << ev
    c = state.competency(competency_id)
    c.evidence_ids << ev.id
    c.status = "in_progress" if c.status == "not_started"
    ev
  end

  def cover(state, competency_id)
    add_evidence(state, competency_id, "#{competency_id}-行动证据-#{rand(10_000)}", %w[action])
    add_evidence(state, competency_id, "#{competency_id}-结果证据-#{rand(10_000)}", %w[result])
    state.competency(competency_id).status = "covered"
  end

  # 构造一轮"证据充分"的 LLM 抽取响应
  def rich_extraction(competency_id, prefix: "经历")
    {
      "vague" => false,
      "evidence" => [
        { "competency_id" => competency_id,
          "summary" => "#{prefix}-#{competency_id}-背景与任务-#{rand(100_000)}",
          "star_tags" => %w[context task], "source" => "direct" },
        { "competency_id" => competency_id,
          "summary" => "#{prefix}-#{competency_id}-个人行动-#{rand(100_000)}",
          "star_tags" => %w[action], "source" => "direct" },
        { "competency_id" => competency_id,
          "summary" => "#{prefix}-#{competency_id}-量化结果-#{rand(100_000)}",
          "star_tags" => %w[result], "source" => "direct" }
      ]
    }
  end

  def vague_extraction
    { "vague" => true, "overall_summary" => "空话", "evidence" => [] }
  end

  def scripted_service(extractions: [], questions: nil, scores: nil)
    questions ||= Array.new(20) { |i| "脚本问题#{i}" }
    fake = InterviewAI::LLM::FakeClient.new(
      extractions: extractions, questions: questions, scores: scores || {}
    )
    [InterviewAI::InterviewService.new(fake), fake]
  end
end

RSpec.configure do |config|
  config.include SpecHelpers
end
