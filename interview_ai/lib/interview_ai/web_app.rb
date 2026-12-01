# frozen_string_literal: true

require "json"
require "rack"

module InterviewAI
  # 最小 Rack 应用：无状态服务 + 可替换的会话存储
  # 生产环境把 SessionStore 换成 Redis/DB 实现即可（接口：save / load / delete）
  class WebApp
    class SessionStore
      def initialize
        @mutex = Mutex.new
        @data = {}
      end

      def save(state)
        @mutex.synchronize { @data[state.session_id] = JSON.generate(state.to_h) }
      end

      def load(id)
        raw = @mutex.synchronize { @data[id] }
        raw && InterviewState.from_h(JSON.parse(raw))
      end

      def delete(id)
        @mutex.synchronize { @data.delete(id) }
      end
    end

    def initialize(service:, profiles:, store: SessionStore.new)
      @service = service
      @profiles = profiles   # { profile_id => Profile }
      @store = store
    end

    def call(env)
      req = Rack::Request.new(env)
      path = req.path_info

      if req.request_method == "POST" && path == "/interviews"
        start_interview(req)
      elsif req.request_method == "POST" && path =~ %r{\A/interviews/[^/]+/answers\z}
        submit_answer(req)
      elsif req.request_method == "POST" && path =~ %r{\A/interviews/[^/]+/finish\z}
        force_finish(req)
      elsif req.request_method == "GET" && path =~ %r{\A/interviews/[^/]+\z}
        show_interview(req)
      else
        json(404, { "error" => "not found" })
      end
    rescue JSON::ParserError
      json(400, { "error" => "请求体不是合法 JSON" })
    rescue StandardError => e
      json(500, { "error" => e.class.name, "message" => e.message })
    end

    private

    def start_interview(req)
      body = parse(req)
      profile = @profiles[body["profile_id"]]
      return json(404, { "error" => "未知岗位 profile_id" }) unless profile

      state, payload = @service.start(profile)
      payload["opening_script"] = profile.opening_script
      @store.save(state)
      json(201, payload)
    end

    def submit_answer(req)
      state = load_session(req)
      return json(404, { "error" => "面试不存在" }) unless state
      return json(409, { "error" => "面试已结束" }) if state.status == "finished"

      body = parse(req)
      return json(400, { "error" => "缺少 answer 字段" }) if body["answer"].to_s.strip.empty?

      state, payload = @service.answer(state, body["answer"])
      @store.save(state)
      json(200, payload)
    end

    def force_finish(req)
      state = load_session(req)
      return json(404, { "error" => "面试不存在" }) unless state

      body = safely_parse(req)
      state, payload = @service.finish(state, body["reason"] || "面试官主动结束")
      @store.save(state)
      json(200, payload)
    end

    def show_interview(req)
      state = load_session(req)
      return json(404, { "error" => "面试不存在" }) unless state

      json(200, {
        "session_id" => state.session_id,
        "status" => state.status,
        "turns_used" => state.turns_used,
        "max_turns" => state.max_turns,
        "finish_reason" => state.finish_reason,
        "competency_states" => state.competency_states.map(&:to_h),
        "messages" => state.messages
      })
    end

    def session_id(req)
      req.path_info.split("/")[2]
    end

    def load_session(req)
      @store.load(session_id(req))
    end

    def parse(req)
      JSON.parse(req.body.read)
    end

    def safely_parse(req)
      raw = req.body.read
      raw.empty? ? {} : JSON.parse(raw)
    end

    def json(status, payload)
      [status, { "content-type" => "application/json; charset=utf-8" },
       [JSON.generate(payload)]]
    end
  end
end
