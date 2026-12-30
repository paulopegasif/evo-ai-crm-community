# frozen_string_literal: true

module Tasks
  # Cria e atualiza tarefas pela API nova: responsáveis com acesso ao espaço, projeto do
  # mesmo espaço, mudança de espaço (novo número, status padrão, descarte de campos),
  # conflito de versão (lock_version) e histórico.
  class TaskWriter
    class Error < StandardError
      attr_reader :details, :status

      def initialize(message, details: nil, status: :unprocessable_entity)
        super(message)
        @details = details
        @status = status
      end
    end

    SCALARS = %w[title task_type start_date due_date all_day estimate_hours custom_fields requester_id
                 priority_id project_id status_id parent_task_id position recurrence].freeze

    def initialize(user)
      @user = user
      @access = Tasks::Access.new(user)
    end

    def create(space:, params:)
      params = params.to_h.stringify_keys
      task = ::Task.new(space: space, created_by: @user, actor: @user)
      if params['parent_task_id'].present?
        parent = ::Task.find(params['parent_task_id'])
        raise Error.new('tarefa-mãe não encontrada', status: :not_found) unless @access.can_view_task?(parent)

        task.parent_task = parent
      end
      assign(task, params.except('parent_task_id'))
      ::Task.transaction do
        task.save!
        Tasks::ActivityRecorder.created(task, @user)
        sync_people(task, params)
      end
      task
    end

    def update(task, params)
      params = params.to_h.stringify_keys
      check_version!(task, params)
      ::Task.transaction do
        move_space!(task, params) if params['space_id'].present? && params['space_id'] != task.space_id
        task.actor = @user
        assign(task, params.except('space_id'))
        task.save!
        Tasks::ActivityRecorder.updated(task, @user, task.saved_changes)
        sync_people(task, params)
      end
      task
    end

    private

    def check_version!(task, params)
      return if params['lock_version'].blank?
      return if params['lock_version'].to_i == task.lock_version

      raise Error.new('a tarefa foi alterada por outra pessoa; recarregue', status: :conflict)
    end

    def assign(task, params)
      attrs = params.slice(*SCALARS)
      attrs['body'] = params['body'] if params.key?('body')
      attrs['plain_body'] = params['description'] if params.key?('description') && !params.key?('body')
      if attrs.key?('recurrence')
        attrs['recurrence'] = Tasks::RecurrenceRule.normalize(attrs['recurrence'])
      end
      if attrs['status_id'].blank? && params['status_category'].present?
        attrs['status_id'] = (task.space.default_status_for_category(params['status_category']) || task.status)&.id
      end
      attrs.delete('status_id') if attrs.key?('status_id') && attrs['status_id'].blank?
      task.assign_attributes(attrs)
    rescue ArgumentError => e
      raise Error, "recorrência inválida: #{e.message}"
    end

    def sync_people(task, params)
      if params.key?('assignee_ids')
        ids = Array(params['assignee_ids']).compact_blank.map(&:to_s).uniq
        check_people!(task, ids)
        before = task.assignees.map(&:id)
        task.assignments.where.not(user_id: ids).delete_all
        (ids - before).each { |uid| task.assignments.create!(user_id: uid) }
        record_people(task, 'assignees', before, ids)
      end
      if params.key?('requester_id') && params['requester_id'].present?
        check_people!(task, [params['requester_id'].to_s])
      end
      task.association(:assignees).reset
    end

    def check_people!(task, ids)
      return if ids.empty?

      users = User.where(id: ids).to_a
      missing = ids - users.map(&:id)
      raise Error.new('usuário inválido', details: { user_ids: missing }) if missing.any?

      without = users.reject { |u| Tasks::Access.new(u).can_view_space?(task.space) }
      return if without.empty?

      raise Error.new('usuário sem acesso ao espaço', details: { user_ids: without.map(&:id) })
    end

    def record_people(task, field, before, after)
      return if before.sort == after.sort

      Tasks::ActivityRecorder.record(task, @user, 'people_changed',
                                     { 'field' => field, 'added' => after - before, 'removed' => before - after })
    end

    # Mover de espaço (tasks/task-items "Mover de espaço"): exige confirmação quando há
    # valores de campos que não existem no destino; novo número e status padrão de lá.
    def move_space!(task, params)
      target = Tasks::Space.find(params['space_id'])
      raise Error.new('espaço não encontrado', status: :not_found) unless @access.at_least?(target, :member)
      raise Error, 'subtarefas mudam de espaço junto com a mãe' if task.parent_task_id.present?

      lost = task.custom_fields.keys
      if lost.any? && params['confirm_discard_fields'].to_s != 'true'
        raise Error.new('valores de campos serão descartados', details: { discard_fields: lost, requires_confirmation: true })
      end

      descendants = task.descendants
      move_one(task, target)
      descendants.each do |t|
        t.parent_task&.reload
        move_one(t, target)
      end
      Tasks::ActivityRecorder.record(task, @user, 'moved_space', { 'to' => { 'id' => target.id, 'name' => target.name } })
    end

    def move_one(task, target)
      task.actor = @user
      task.space = target
      task.custom_fields = {}
      task.project = nil
      task.priority = nil
      task.status = target.default_status_for_category(task.status_category) || target.default_status
      task.number = target.allocate_number!
      task.save!
    end
  end
end
