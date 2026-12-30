# frozen_string_literal: true

# Busca rápida por ID (TECH-42), título e texto do corpo, em todos os espaços acessíveis.
class Api::V1::Tasks::SearchController < Api::V1::Tasks::BaseController
  def index
    q = params[:q].to_s.strip
    return success_response(data: []) if q.length < 2

    query = Tasks::Query.new(user: Current.user, params: { 'q' => q, 'include_subtasks' => true, 'per_page' => 20,
                                                          'sort' => [{ 'field' => 'updated_at', 'dir' => 'desc' }] })
    tasks = query.results.to_a
    projects = Tasks::Project.active.where(space_id: access.visible_spaces.select(:id))
                             .where('task_projects.name ILIKE ?', "%#{Tasks::Project.sanitize_sql_like(q)}%").limit(10)
    success_response(data: {
                       tasks: tasks.map { |t| Tasks::Serializer.task(t) },
                       projects: projects.map { |p| { id: p.id, space_id: p.space_id, name: p.name, icon: p.icon } }
                     })
  end
end
