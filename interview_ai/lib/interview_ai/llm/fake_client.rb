# frozen_string_literal: true

module InterviewAI
  module LLM
    # 脚本化假客户端：无需 API Key 即可跑通完整面试流程，供演示与单元测试使用
    #
    # 工作方式：根据 prompt 中出现的工具标识判断调用类型，
    # 然后按脚本数组顺序逐个返回（脚本耗尽后给出通用响应）
    class FakeClient
      attr_reader :calls

      def initialize(extractions: [], questions: [], scores: nil)
        @extractions = extractions
        @questions = questions
        @scores = scores || {}          # competency_id => score Hash
        @calls = []
        @extract_idx = 0
        @question_idx = 0
      end

      def complete(messages:, tools:, tool_name:)
        prompt = messages.first["content"].to_s
        @calls << { tool_name: tool_name, prompt: prompt }

        case tool_name
        when Extractor::TOOL_NAME
          take(@extractions, @extract_idx).tap { @extract_idx += 1 }
        when Composer::TOOL_NAME
          take_question(prompt)
        when Scorer::TOOL_NAME
          cid = prompt[/能力项「(.+?)」/, 1]
          cid ||= prompt[/能力项ID[：:]\s*(\w+)/, 1]
          @scores.find { |id, _| prompt.include?(id) }&.last || heuristic_score
        else
          raise "FakeClient 不支持的工具: #{tool_name}"
        end
      end

      private

      def take(arr, idx)
        arr[idx] || { "vague" => true, "overall_summary" => "脚本耗尽，按空泛回答处理",
                      "evidence" => [] }
      end

      # 问题脚本可以是字符串数组，也可以是 {angle => question} 的 Hash
      def take_question(prompt)
        item = @questions[@question_idx]
        @question_idx += 1
        q =
          if item.is_a?(Hash)
            angle = prompt[/本轮提问角度\s*\n\s*(\w+)/, 1]
            item[angle] || item.values.first
          else
            item
          end
        { "question" => q || "请再举一个具体的例子来说明。" }
      end

      def heuristic_score
        {
          "dimension_scores" => {
            "specificity" => 1, "personal_contribution" => 1,
            "competency_relevance" => 1, "result_quality" => 1,
            "logic_consistency" => 1
          },
          "strengths" => "FakeClient 占位评分",
          "concerns" => "非真实模型评分",
          "rationale" => "离线脚本生成"
        }
      end
    end
  end
end
