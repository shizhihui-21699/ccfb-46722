# frozen_string_literal: true

require "spec_helper"
require "rack/test"

RSpec.describe InterviewAI::WebApp do
  include Rack::Test::Methods

  let(:profile) { build_profile }
  let(:service) { InterviewAI::InterviewService.new(InterviewAI::LLM::FakeClient.new) }
  let(:app) do
    described_class.new(
      service: service,
      profiles: { "test_job" => profile }
    )
  end

  def json_body
    JSON.parse(last_response.body)
  end

  it "POST /interviews 创建面试并返回首个问题" do
    post "/interviews", { "profile_id" => "test_job" }.to_json,
         { "CONTENT_TYPE" => "application/json" }

    expect(last_response.status).to eq(201)
    expect(json_body["session_id"]).to match(/\Aint_/)
    expect(json_body["question"]).not_to be_empty
    expect(json_body["competency_id"]).to eq("c1")
  end

  it "未知岗位返回 404" do
    post "/interviews", { "profile_id" => "nope" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(404)
  end

  it "完整生命周期：创建 -> 回答 -> 查询 -> 结束拿报告" do
    post "/interviews", { "profile_id" => "test_job" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    session_id = json_body["session_id"]

    post "/interviews/#{session_id}/answers", { "answer" => "我的回答" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(200)
    expect(json_body["turns_used"]).to eq(1)

    get "/interviews/#{session_id}"
    expect(last_response.status).to eq(200)
    expect(json_body["status"]).to eq("active")
    expect(json_body["messages"].size).to eq(3) # 开场问题 + 候选人回答 + 追问

    post "/interviews/#{session_id}/finish", { "reason" => "测试结束" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(200)
    expect(json_body["type"]).to eq("report")
    expect(json_body["report"]["session_id"]).to eq(session_id)

    # 结束后再回答得到 409
    post "/interviews/#{session_id}/answers", { "answer" => "迟到的回答" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(409)
  end

  it "不存在的会话返回 404" do
    get "/interviews/int_missing"
    expect(last_response.status).to eq(404)
  end

  it "非法 JSON 返回 400" do
    post "/interviews", "{not-json".dup, { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(400)
  end

  it "回答为空返回 400" do
    post "/interviews", { "profile_id" => "test_job" }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    session_id = json_body["session_id"]

    post "/interviews/#{session_id}/answers", { "answer" => "   " }.to_json,
         { "CONTENT_TYPE" => "application/json" }
    expect(last_response.status).to eq(400)
  end
end
