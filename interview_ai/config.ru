# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("lib", __dir__)

require "interview_ai"

# 生产启动：
#   ANTHROPIC_API_KEY=sk-... rackup -p 9292 config.ru
# 本地无 Key 调试时可设置 INTERVIEW_AI_OFFLINE=1，使用 FakeClient（不会产生真实评分）
profile = InterviewAI::Profile.load(
  File.expand_path("config/backend_engineer_profile.yml", __dir__)
)

llm_client =
  if ENV["INTERVIEW_AI_OFFLINE"] == "1"
    InterviewAI::LLM::FakeClient.new
  else
    InterviewAI::LLM::Client.new
  end

service = InterviewAI::InterviewService.new(llm_client)

run InterviewAI::WebApp.new(
  service: service,
  profiles: { profile.id => profile }
)
