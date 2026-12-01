# frozen_string_literal: true

require_relative "interview_ai/types"
require_relative "interview_ai/profile"
require_relative "interview_ai/sufficiency"
require_relative "interview_ai/planner"
require_relative "interview_ai/llm/client"
require_relative "interview_ai/llm/fake_client"
require_relative "interview_ai/llm/extractor"
require_relative "interview_ai/llm/composer"
require_relative "interview_ai/llm/scorer"
require_relative "interview_ai/scoring_engine"
require_relative "interview_ai/interview_service"
require_relative "interview_ai/web_app"

module InterviewAI
  VERSION = "0.1.0"
end
