# frozen_string_literal: true

require "yaml"

module InterviewAI
  # 岗位能力模型（YAML 加载 + 不可变配置访问）
  class Profile
    attr_reader :raw

    def initialize(raw)
      @raw = raw
    end

    def self.load(path)
      raw = YAML.safe_load(File.read(path), permitted_classes: [Symbol], aliases: true)
      new(raw)
    end

    def self.from_h(h)
      new(h)
    end

    def id
      @raw["id"]
    end

    def name
      @raw["name"]
    end

    def settings
      @raw["settings"] || {}
    end

    def competencies
      @raw["competencies"] || []
    end

    def competency_ids
      competencies.map { |c| c["id"] }
    end

    def find_competency(id)
      competencies.find { |c| c["id"] == id }
    end

    def default_dimensions
      @raw["default_dimensions"] || []
    end

    def dimensions_for(competency_id)
      comp = find_competency(competency_id)
      comp && comp["dimensions"] ? comp["dimensions"] : default_dimensions
    end

    def sufficiency_for(competency_id)
      comp = find_competency(competency_id)
      (comp && comp["sufficiency"]) || settings["sufficiency"] ||
        { "min_evidence" => 2, "required_stars" => %w[action result] }
    end

    def max_questions_per_competency
      settings["max_questions_per_competency"] || 3
    end

    def bands
      settings["bands"] || []
    end

    def opening_script
      settings["opening_script"]
    end

    def to_h
      @raw
    end
  end
end
