# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module InterviewAI
  module LLM
    # Anthropic Messages API 的极简客户端（仅标准库 net/http）
    #
    # 设计约束：
    # - 所有上层模块只依赖 #complete(messages, tools, tool_name) 这一个方法，
    #   测试与离线演示可注入 FakeClient，生产环境替换为本类即可
    # - 强制 tool_use 结构化输出，模型不返回自由文本
    # - 网络/限流错误自动指数退避重试，最终失败抛出 LLMError，由服务层降级
    class Client
      class LLMError < StandardError; end

      DEFAULT_BASE_URL = "https://api.anthropic.com".freeze
      API_VERSION = "2023-06-01".freeze

      def initialize(api_key: nil, model: nil, base_url: nil, timeout: 60, max_retries: 3)
        @api_key = api_key || ENV["ANTHROPIC_API_KEY"]
        @model = model || ENV["INTERVIEW_AI_MODEL"] || "claude-sonnet-5-5"
        @base_url = base_url || ENV["ANTHROPIC_BASE_URL"] || DEFAULT_BASE_URL
        @timeout = timeout
        @max_retries = max_retries
        raise LLMError, "缺少 ANTHROPIC_API_KEY" if @api_key.nil? || @api_key.empty?
      end

      # messages: [{role: "user"/"assistant", content: "..."}]
      # tools:    Anthropic tool 定义数组
      # tool_name: 强制模型调用的 tool 名称（tool_choice）
      # 返回该 tool 的 input Hash
      def complete(messages:, tools:, tool_name:)
        body = {
          model: @model,
          max_tokens: 2048,
          messages: messages,
          tools: tools,
          tool_choice: { type: "tool", name: tool_name }
        }

        raw = request_with_retry("/v1/messages", body)
        extract_tool_input(raw, tool_name)
      end

      private

      def request_with_retry(path, body)
        attempt = 0
        begin
          request(path, body)
        rescue SystemCallError, Net::HTTPError, LLMError => e
          attempt += 1
          raise if attempt > @max_retries

          sleep(backoff_seconds(attempt))
          retry
        end
      end

      def backoff_seconds(attempt)
        # 0.5s, 1s, 2s ...（不使用 Time/Random，保持行为可预测）
        0.5 * (2**(attempt - 1))
      end

      def request(path, body)
        uri = URI.join(@base_url, path)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = @timeout
        http.read_timeout = @timeout

        req = Net::HTTP::Post.new(uri.request_uri)
        req["x-api-key"] = @api_key
        req["anthropic-version"] = API_VERSION
        req["content-type"] = "application/json"
        req.body = JSON.generate(body)

        res = http.request(req)
        unless res.is_a?(Net::HTTPSuccess)
          raise LLMError, "LLM 请求失败 HTTP #{res.code}: #{truncate(res.body)}"
        end

        JSON.parse(res.body)
      rescue JSON::ParserError => e
        raise LLMError, "LLM 响应解析失败: #{e.message}"
      end

      def extract_tool_input(payload, tool_name)
        content = payload["content"] || []
        block = content.find { |item| item["type"] == "tool_use" && item["name"] == tool_name }
        raise LLMError, "LLM 未返回期望的 tool_use(#{tool_name})" unless block

        block["input"] || {}
      end

      def truncate(text)
        text.to_s.length > 300 ? "#{text[0, 300]}..." : text.to_s
      end
    end
  end
end
