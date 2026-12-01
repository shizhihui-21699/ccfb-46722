# frozen_string_literal: true

require "json"
require "securerandom"

module InterviewAI
  # 单条行为证据：候选人主动提到或在追问中给出的一个可核查事实片段
  class Evidence
    attr_accessor :id, :competency_id, :summary, :star_tags, :source, :duplicate, :turn

    def initialize(competency_id:, summary:, star_tags:, source:, turn:, id: nil)
      @id = id || "ev_#{SecureRandom.hex(6)}"
      @competency_id = competency_id
      @summary = summary
      @star_tags = star_tags || []            # ["context","task","action","result"]
      @source = source                        # "direct"（针对当前能力项回答）/ "volunteered"（候选人主动提及）
      @duplicate = false                      # 与已有证据重复时由服务层置 true
      @turn = turn
    end

    def to_h
      {
        "id" => id, "competency_id" => competency_id, "summary" => summary,
        "star_tags" => star_tags, "source" => source,
        "duplicate" => duplicate, "turn" => turn
      }
    end

    def self.from_h(h)
      e = new(
        id: h["id"], competency_id: h["competency_id"], summary: h["summary"],
        star_tags: h["star_tags"], source: h["source"], turn: h["turn"]
      )
      e.duplicate = h["duplicate"] || false
      e
    end
  end

  # 单个能力项的面试进展
  class CompetencyState
    attr_accessor :id, :status, :evidence_ids, :angles_used, :questions_asked,
                  :vague_count, :sufficiency_result

    # status: not_started / in_progress / covered / exhausted（问满轮数仍证据不足）
    def initialize(id:)
      @id = id
      @status = "not_started"
      @evidence_ids = []
      @angles_used = []
      @questions_asked = 0
      @vague_count = 0
      @sufficiency_result = nil
    end

    def to_h
      {
        "id" => id, "status" => status, "evidence_ids" => evidence_ids,
        "angles_used" => angles_used, "questions_asked" => questions_asked,
        "vague_count" => vague_count, "sufficiency_result" => sufficiency_result
      }
    end

    def self.from_h(h)
      c = new(id: h["id"])
      c.status = h["status"]
      c.evidence_ids = h["evidence_ids"] || []
      c.angles_used = h["angles_used"] || []
      c.questions_asked = h["questions_asked"] || 0
      c.vague_count = h["vague_count"] || 0
      c.sufficiency_result = h["sufficiency_result"]
      c
    end
  end

  # 整场面试的可序列化状态
  class InterviewState
    attr_accessor :session_id, :profile, :turns_used, :max_turns,
                  :current_competency_id, :competency_states, :evidence,
                  :messages, :status, :finish_reason

    # status: active / finished
    def initialize(profile:, session_id: nil, max_turns: nil)
      @session_id = session_id || "int_#{SecureRandom.hex(8)}"
      @profile = profile
      @turns_used = 0
      @max_turns = max_turns || profile.settings["max_turns"]
      @current_competency_id = nil
      @competency_states = profile.competencies.map { |c| CompetencyState.new(id: c["id"]) }
      @evidence = []
      @messages = []
      @status = "active"
      @finish_reason = nil
    end

    def competency(id)
      @competency_states.find { |c| c.id == id }
    end

    def definition(id)
      profile.find_competency(id)
    end

    def evidence_for(id)
      @evidence.select { |e| e.competency_id == id && !e.duplicate }
    end

    def remaining_turns
      @max_turns - @turns_used
    end

    def uncovered
      @competency_states.reject { |c| c.status == "covered" }
    end

    def never_started
      @competency_states.select { |c| c.status == "not_started" }
    end

    def to_h
      {
        "session_id" => session_id,
        "profile" => profile.to_h,
        "turns_used" => turns_used,
        "max_turns" => max_turns,
        "current_competency_id" => current_competency_id,
        "competency_states" => competency_states.map(&:to_h),
        "evidence" => evidence.map(&:to_h),
        "messages" => messages,
        "status" => status,
        "finish_reason" => finish_reason
      }
    end

    def self.from_h(h)
      profile = Profile.from_h(h["profile"])
      s = new(profile: profile, session_id: h["session_id"], max_turns: h["max_turns"])
      s.turns_used = h["turns_used"]
      s.current_competency_id = h["current_competency_id"]
      s.competency_states = h["competency_states"].map { |c| CompetencyState.from_h(c) }
      s.evidence = h["evidence"].map { |e| Evidence.from_h(e) }
      s.messages = h["messages"] || []
      s.status = h["status"]
      s.finish_reason = h["finish_reason"]
      s
    end
  end
end
