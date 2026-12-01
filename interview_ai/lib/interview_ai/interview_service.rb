# frozen_string_literal: true

require "json"

module InterviewAI
  # 面试编排服务：把 Planner（确定性决策）与 LLM 组件（语言处理）串起来
  #
  # 生命周期：
  #   start  -> 开场 + 第一个问题
  #   answer -> 抽取证据 -> 更新充分性 -> Planner 决策 -> 下一个问题 / 结束
  #   finish -> 逐能力项评分 -> 聚合报告
  class InterviewService
    def initialize(llm_client)
      @extractor = LLM::Extractor.new(llm_client)
      @composer = LLM::Composer.new(llm_client)
      @scorer = LLM::Scorer.new(llm_client)
    end

    # 开始一场面试，返回 state 与第一个问题
    def start(profile)
      state = InterviewState.new(profile: profile)
      move = Planner.next_move(state)
      question = ask_question(state, move)

      state.messages << { "role" => "assistant", "turn" => 0, "content" => question["question"] }
      [state, envelope(state, question, move)]
    end

    # 处理候选人一轮回答，返回 state 与下一条消息（问题或结束通知）
    def answer(state, text)
      raise "面试已结束" if state.status == "finished"

      text = text.to_s.strip
      state.turns_used += 1
      state.messages << { "role" => "user", "turn" => state.turns_used, "content" => text }

      extracted = safely { @extractor.extract(state, text) } || { "vague" => true, "evidence" => [] }
      apply_extraction(state, extracted)
      mark_exhausted_if_needed(state)

      move = Planner.next_move(state)
      if move.type == :finish
        _state, payload = finish(state, move.reason)
        return [state, payload]
      end

      question = ask_question(state, move)
      state.messages << { "role" => "assistant", "turn" => state.turns_used,
                          "content" => question["question"] }
      [state, envelope(state, question, move)]
    end

    # 显式结束（候选人主动终止 / 平台强制收口），产出评分报告
    def finish(state, reason = "平台结束面试")
      return [state, state.messages.last] if state.status == "finished"

      state.status = "finished"
      state.finish_reason = reason
      state.current_competency_id = nil

      raw_scores = {}
      state.profile.competencies.each do |comp|
        id = comp["id"]
        raw_scores[id] = safely { @scorer.score(state, id) } ||
                         @scorer.heuristic_score(state, id)
      end
      report = ScoringEngine.build_report(state, raw_scores)

      state.messages << { "role" => "system", "turn" => state.turns_used,
                          "content" => "面试结束：#{reason}" }
      [state, { "type" => "report", "finish_reason" => reason, "report" => report }]
    end

    # 序列化为 JSON 落库；下一轮 from_json 还原，服务本身保持无状态
    def dump(state)
      JSON.generate(state.to_h)
    end

    def self.load(json)
      InterviewState.from_h(JSON.parse(json))
    end

    private

    # 把抽取结果写入状态：校验能力项 id、去重、归属能力项、刷新充分性
    def apply_extraction(state, extracted)
      current = state.current_competency_id
      vague = extracted["vague"] == true
      items = extracted["evidence"] || []

      items.each do |item|
        cid = item["competency_id"]
        next unless valid_competency?(state, cid) # 模型幻觉 id / 跑题内容直接丢弃

        ev = Evidence.new(
          competency_id: cid,
          summary: item["summary"].to_s,
          star_tags: sanitize_star_tags(item["star_tags"]),
          source: item["source"] == "volunteered" ? "volunteered" : "direct",
          turn: state.turns_used
        )
        ev.duplicate = duplicate?(state, ev)
        state.evidence << ev
        next if ev.duplicate

        comp_state = state.competency(cid)
        comp_state.status = "in_progress" if comp_state.status == "not_started"
        comp_state.evidence_ids << ev.id
      end

      if current && (comp_state = state.competency(current))
        comp_state.vague_count += 1 if vague
        refresh_sufficiency(state, current)
      end

      # 候选人主动提及的经历也可能让其他能力项提前达到充分
      state.evidence.map(&:competency_id).uniq.each do |cid|
        refresh_sufficiency(state, cid)
      end
    end

    def refresh_sufficiency(state, competency_id)
      comp_state = state.competency(competency_id)
      return if comp_state.status == "covered"

      result = Sufficiency.evaluate(
        state.evidence_for(competency_id),
        state.profile.sufficiency_for(competency_id)
      )
      comp_state.sufficiency_result = {
        "sufficient" => result.sufficient,
        "reasons" => result.reasons,
        "missing_stars" => result.missing_stars,
        "evidence_count" => result.evidence_count
      }
      if result.sufficient
        comp_state.status = "covered"
        state.current_competency_id = nil if state.current_competency_id == competency_id
      end
    end

    # 单项问满轮数仍不充分：标记 exhausted，Planner 之后跳过它
    def mark_exhausted_if_needed(state)
      return unless state.current_competency_id

      c = state.competency(state.current_competency_id)
      return unless c
      return if c.status == "covered"

      limit = state.profile.max_questions_per_competency
      c.status = "exhausted" if c.questions_asked >= limit
    end

    def ask_question(state, move)
      if move.angle == "open"
        state.current_competency_id = move.competency_id
      end
      result = @composer.compose(state, move.competency_id, move.angle)
      result = { "question" => @composer.fallback_question(state, move.competency_id, move.angle) } if result["question"].to_s.empty?

      record_question(state, move)
      result.merge("move_reason" => move.reason)
    end

    def record_question(state, move)
      c = state.competency(move.competency_id)
      c.questions_asked += 1
      c.angles_used << move.angle unless c.angles_used.include?(move.angle)
      c.status = "in_progress" if c.status == "not_started"
    end

    def envelope(state, question, move)
      {
        "type" => "question",
        "session_id" => state.session_id,
        "turns_used" => state.turns_used,
        "max_turns" => state.max_turns,
        "remaining_turns" => state.remaining_turns,
        "competency_id" => move.competency_id,
        "angle" => move.angle,
        "move_reason" => move.reason,
        "question" => question["question"],
        "competency_progress" => state.competency_states.map(&:to_h)
      }
    end

    def valid_competency?(state, cid)
      cid && state.profile.competency_ids.include?(cid)
    end

    def sanitize_star_tags(tags)
      Array(tags).select { |t| %w[context task action result].include?(t) }.uniq
    end

    # 同一能力项内做摘要包含式去重，避免对同一经历反复追问
    def duplicate?(state, ev)
      state.evidence.any? do |old|
        next false if old.competency_id != ev.competency_id

        a = old.summary
        b = ev.summary
        next false if a.empty? || b.empty?

        a.include?(b) || b.include?(a) || jaccard(a, b) >= 0.72
      end
    end

    # 中文按 bigram 切分的 Jaccard 相似度，纯 Ruby、零依赖
    def jaccard(a, b)
      sa = bigrams(a)
      sb = bigrams(b)
      return 0.0 if sa.empty? || sb.empty?

      (sa & sb).size.to_f / (sa | sb).size
    end

    def bigrams(text)
      chars = text.gsub(/\s+/, "").chars
      chars.each_cons(2).map { |x, y| x + y }.uniq
    end

    def safely
      yield
    rescue LLM::Client::LLMError => e
      warn "[InterviewAI] LLM 调用降级: #{e.message}"
      nil
    end
  end
end
