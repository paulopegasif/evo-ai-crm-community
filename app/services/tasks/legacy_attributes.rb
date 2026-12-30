# frozen_string_literal: true

module Tasks
  # Traduz os atributos da API antiga de tarefas de card (D9) para o modelo novo:
  # description → corpo, priority (low…urgent ou 0..3) → prioridade do espaço pela `key`,
  # assigned_to_id ou assignee_ids → responsáveis, status (pending/completed/cancelled/overdue) → status do grupo.
  class LegacyAttributes
    PRIORITY_KEYS = %w[low medium high urgent].freeze
    STATUS_CATEGORY = { 'pending' => :todo, 'overdue' => :todo, 'completed' => :done, 'cancelled' => :cancelled }.freeze

    def initialize(space)
      @space = space
    end

    def call(params)
      params = params.to_h.symbolize_keys
      attrs = params.slice(:title, :task_type, :due_date, :parent_task_id, :position, :metadata)
      attrs[:plain_body] = params[:description] if params.key?(:description)
      if params.key?(:priority)
        key = priority_key(params[:priority])
        attrs[:priority] = key && @space.priorities.find_by(key: key)
      end
      attrs[:assignee_ids] = Array(params[:assigned_to_id]).compact_blank if params.key?(:assigned_to_id)
      # Lista completa de responsáveis (modal do card); tem precedência sobre assigned_to_id.
      attrs[:assignee_ids] = Array(params[:assignee_ids]).compact_blank if params.key?(:assignee_ids)
      if params[:status].present? && (category = STATUS_CATEGORY[params[:status].to_s])
        attrs[:status] = @space.default_status_for_category(category)
      end
      attrs[:metadata] ||= {} if attrs.key?(:metadata) && attrs[:metadata].nil?
      attrs
    end

    def priority_key(value)
      return nil if value.blank?
      return PRIORITY_KEYS[value.to_i] if value.to_s.match?(/\A\d\z/)

      value.to_s if PRIORITY_KEYS.include?(value.to_s)
    end
  end
end
