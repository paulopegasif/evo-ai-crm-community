# frozen_string_literal: true

module Tasks
  # DSL única de filtros, ordenação e paginação de tarefas (D10), usada pela API, pelas
  # visões salvas e por "Minhas tarefas".
  #
  #   { filters: [{ field: 'assignee', op: 'in', value: ['me'] },
  #               { field: 'cf:<definition_id>', op: 'contains', value: '<option_id>' }],
  #     sort: [{ field: 'due_date', dir: 'asc' }], include_subtasks: false, q: 'texto',
  #     page: 1, per_page: 50 }
  class Query
    class InvalidFilter < StandardError; end

    FIELDS = %w[status status_category assignee requester created_by priority project space due_date start_date
                created_at completed_at title task_type pipeline_item linked parent number].freeze
    SORTABLE = { 'due_date' => 'tasks.due_date', 'start_date' => 'tasks.start_date', 'created_at' => 'tasks.created_at',
                 'updated_at' => 'tasks.updated_at', 'completed_at' => 'tasks.completed_at', 'title' => 'tasks.title',
                 'number' => 'tasks.number', 'position' => 'tasks.position',
                 'priority' => 'COALESCE(task_priorities.weight, -1)', 'status' => 'task_statuses.position' }.freeze
    MAX_PER_PAGE = 200

    def initialize(user:, scope: ::Task.all, params: {})
      @user = user
      @base = scope
      @params = normalize(params)
    end

    def relation
      @relation ||= begin
        rel = Tasks::Access.new(@user).visible_tasks(@base)
        rel = rel.root_tasks unless truthy?(@params['include_subtasks'])
        rel = text_search(rel, @params['q']) if @params['q'].present?
        Array(@params['filters']).each { |f| rel = apply(rel, f.to_h.stringify_keys) }
        rel
      end
    end

    def results
      rel = sorted(relation.left_joins(:priority, :status))
      rel.includes(:status, :priority, :assignees, :requester, :created_by, :space)
         .offset((page - 1) * per_page).limit(per_page)
    end

    def total
      relation.count
    end

    def page
      [@params['page'].to_i, 1].max
    end

    def per_page
      value = @params['per_page'].to_i
      value.positive? ? [value, MAX_PER_PAGE].min : 50
    end

    private

    def normalize(params)
      params = params.to_unsafe_h if params.respond_to?(:to_unsafe_h)
      params = params.to_h.deep_stringify_keys
      params['filters'] = JSON.parse(params['filters']) if params['filters'].is_a?(String)
      params['sort'] = JSON.parse(params['sort']) if params['sort'].is_a?(String)
      params
    rescue JSON::ParserError
      raise InvalidFilter, 'filtros inválidos'
    end

    def truthy?(value)
      ActiveModel::Type::Boolean.new.cast(value) == true
    end

    def text_search(rel, q)
      q = q.to_s.strip
      if (m = q.match(/\A([A-Za-z]{2,6})-(\d+)\z/))
        by_ref = rel.joins(:space).where(task_spaces: { prefix: m[1].upcase }, number: m[2].to_i)
        return by_ref if by_ref.exists?
      end
      like = "%#{::Task.sanitize_sql_like(q)}%"
      rel.where('tasks.title ILIKE :q OR tasks.body_text ILIKE :q', q: like)
    end

    def ids_for(value)
      Array(value).map { |v| v.to_s == 'me' ? @user.id : v.to_s }
    end

    # rubocop:disable Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/AbcSize
    def apply(rel, filter)
      field = filter['field'].to_s
      op = filter['op'].to_s.presence || 'in'
      value = filter['value']
      return custom_field(rel, field.delete_prefix('cf:'), op, value) if field.start_with?('cf:')
      raise InvalidFilter, "campo desconhecido: #{field}" unless FIELDS.include?(field)

      case field
      when 'status' then set_filter(rel, 'tasks.status_id', op, value)
      when 'status_category'
        cats = Array(value).map { |c| Tasks::CATEGORIES[c.to_s.to_sym] || c.to_i }
        op == 'not_in' ? rel.where.not(status_category: cats) : rel.where(status_category: cats)
      when 'assignee' then person(rel, Tasks::Assignee, op, value)
      when 'requester' then set_filter(rel, 'tasks.requester_id', op, ids_for(value))
      when 'created_by' then set_filter(rel, 'tasks.created_by_id', op, ids_for(value))
      when 'priority' then set_filter(rel, 'tasks.priority_id', op, value)
      when 'project' then set_filter(rel, 'tasks.project_id', op, value)
      when 'space' then set_filter(rel, 'tasks.space_id', op, value)
      when 'parent' then set_filter(rel, 'tasks.parent_task_id', op, value)
      when 'pipeline_item' then set_filter(rel, 'tasks.pipeline_item_id', op, value)
      when 'task_type' then set_filter(rel, 'tasks.task_type', op, Array(value).map { |v| ::Task.task_types[v.to_s] })
      when 'title' then rel.where('tasks.title ILIKE ?', "%#{::Task.sanitize_sql_like(value.to_s)}%")
      when 'number' then rel.where(number: Array(value).map(&:to_i))
      when 'linked'
        type, id = value.to_h.stringify_keys.values_at('type', 'id')
        rel.where(id: Tasks::Link.where(linkable_type: type, linkable_id: id).select(:task_id))
      else date_filter(rel, "tasks.#{field}", op, value)
      end
    end
    # rubocop:enable Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/AbcSize

    def set_filter(rel, column, op, value)
      values = Array(value)
      case op
      when 'empty' then rel.where("#{column} IS NULL")
      when 'not_empty' then rel.where("#{column} IS NOT NULL")
      when 'not_in' then rel.where("#{column} IS NULL OR #{column} NOT IN (?)", values.presence || [nil])
      else rel.where("#{column} IN (?)", values.presence || [nil])
      end
    end

    def person(rel, join_model, op, value)
      ids = ids_for(value)
      sub = join_model.select(:task_id)
      case op
      when 'empty' then rel.where.not(id: join_model.select(:task_id))
      when 'not_empty' then rel.where(id: sub)
      when 'not_in' then rel.where.not(id: sub.where(user_id: ids))
      when 'all' then ids.reduce(rel) { |r, uid| r.where(id: join_model.where(user_id: uid).select(:task_id)) }
      else rel.where(id: sub.where(user_id: ids))
      end
    end

    # Operadores de data: before, after, on, between ([de, até]), empty, not_empty, overdue, today,
    # this_week, next_days (n). Datas em ISO 8601.
    def date_filter(rel, column, op, value)
      now = Time.current
      case op
      when 'empty' then rel.where("#{column} IS NULL")
      when 'not_empty' then rel.where("#{column} IS NOT NULL")
      when 'before' then rel.where("#{column} < ?", parse_time(value))
      when 'after' then rel.where("#{column} > ?", parse_time(value))
      when 'on' then rel.where(column => parse_time(value).all_day)
      when 'between'
        from, to = Array(value)
        rel.where(column => parse_time(from).beginning_of_day..parse_time(to).end_of_day)
      when 'overdue' then rel.open_tasks.where("#{column} < ?", now)
      when 'today' then rel.where(column => now.all_day)
      when 'this_week' then rel.where(column => now.all_week)
      when 'next_days' then rel.where(column => now..(now + value.to_i.days).end_of_day)
      else raise InvalidFilter, "operador inválido: #{op}"
      end
    end

    def parse_time(value)
      Time.zone.parse(value.to_s) || raise(InvalidFilter, 'data inválida')
    end

    def custom_field(rel, definition_id, op, value)
      definition = Tasks::FieldDefinition.find_by(id: definition_id)
      raise InvalidFilter, 'campo customizado desconhecido' unless definition

      key = ::Task.connection.quote(definition.id)
      path = "tasks.custom_fields -> #{key}"
      text = "tasks.custom_fields ->> #{key}"
      case op
      when 'empty' then rel.where("#{path} IS NULL")
      when 'not_empty' then rel.where("#{path} IS NOT NULL")
      when 'eq'
        if definition.type_number?
          rel.where("(#{text})::numeric = ?", value.to_d)
        else
          rel.where('tasks.custom_fields @> ?', { definition.id => coerce(definition, value) }.to_json)
        end
      when 'contains', 'in'
        values = Array(value).map(&:to_s)
        if definition.type_multi_select? || definition.type_person?
          conds = values.map { |v| ::Task.sanitize_sql(['tasks.custom_fields @> ?', { definition.id => [v] }.to_json]) }
          rel.where(conds.join(' OR '))
        elsif definition.type_text? || definition.type_url?
          rel.where("#{text} ILIKE ?", "%#{::Task.sanitize_sql_like(value.to_s)}%")
        else
          rel.where("#{text} IN (?)", values)
        end
      when 'gt' then rel.where("(#{text})::numeric > ?", value.to_d)
      when 'lt' then rel.where("(#{text})::numeric < ?", value.to_d)
      when 'before' then rel.where("(#{text})::date < ?", Date.parse(value.to_s))
      when 'after' then rel.where("(#{text})::date > ?", Date.parse(value.to_s))
      else raise InvalidFilter, "operador inválido: #{op}"
      end
    rescue ArgumentError, Date::Error
      raise InvalidFilter, 'valor inválido'
    end

    def coerce(definition, value)
      definition.type_checkbox? ? ActiveModel::Type::Boolean.new.cast(value) == true : value.to_s
    end

    def sorted(rel)
      sorts = Array(@params['sort']).map { |s| s.to_h.stringify_keys }
      sorts = [{ 'field' => 'position', 'dir' => 'asc' }, { 'field' => 'created_at', 'dir' => 'asc' }] if sorts.empty?
      sorts.reduce(rel) do |r, s|
        column = SORTABLE[s['field'].to_s]
        next r unless column

        dir = s['dir'].to_s.casecmp('desc').zero? ? 'DESC' : 'ASC'
        r.order(Arel.sql("#{column} #{dir} NULLS LAST"))
      end.order('tasks.id')
    end
  end
end
