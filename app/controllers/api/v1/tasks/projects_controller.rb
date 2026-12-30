# frozen_string_literal: true

class Api::V1::Tasks::ProjectsController < Api::V1::Tasks::BaseController
  def index
    scope = Tasks::Project.where(space_id: visible_space_ids).includes(:status, :priority, :owner, :members)
    scope = scope.where(space_id: params[:space_id]) if params[:space_id].present?
    scope = params[:archived] == 'true' ? scope.where.not(archived_at: nil) : scope.active
    scope = scope.where('task_projects.name ILIKE ?', "%#{Tasks::Project.sanitize_sql_like(params[:q])}%") if params[:q].present?
    projects = scope.order(:position, :name).to_a
    stats = Tasks::ProjectStats.for(projects)
    success_response(data: projects.map { |p| Tasks::Serializer.project(p, stats: stats[p.id]) })
  end

  def show
    project = find_project!
    success_response(data: Tasks::Serializer.project(project, stats: Tasks::ProjectStats.for([project])[project.id], full: true))
  end

  def create
    space = find_space!(params.require(:project).require(:space_id))
    require_role!(space, :member)
    if params.dig(:project, :template_id).present?
      template = space.templates.where(kind: :project).find(params.dig(:project, :template_id))
      result = Tasks::TemplateInstantiator.new(template, Current.user).instantiate_project(project_params.to_h)
      project = result.record
    else
      project = space.projects.create!(project_params.merge(created_by: Current.user))
    end
    sync_members(project)
    success_response(data: Tasks::Serializer.project(project.reload, stats: Tasks::ProjectStats.for([project])[project.id],
                                                                      full: true),
                     meta: { warnings: result&.warnings }.compact, status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def update
    project = find_project!
    require_role!(project.space, :member)
    if params.dig(:project, :lock_version).present? && params.dig(:project, :lock_version).to_i != project.lock_version
      return render_conflict(nil)
    end

    attrs = project_params
    attrs[:custom_fields] = validated_fields(project.space, attrs[:custom_fields]) if attrs.key?(:custom_fields)
    project.update!(attrs)
    sync_members(project)
    success_response(data: Tasks::Serializer.project(project.reload, stats: Tasks::ProjectStats.for([project])[project.id],
                                                                      full: true))
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  # Com tarefas: arquiva. Sem tarefas: exclui.
  def destroy
    project = find_project!
    require_role!(project.space, :admin)
    if project.tasks.exists?
      project.update!(archived_at: Time.current)
      success_response(data: { archived: true })
    else
      project.destroy!
      success_response(data: { deleted: true })
    end
  end

  def unarchive
    project = find_project!
    require_role!(project.space, :admin)
    project.update!(archived_at: nil)
    success_response(data: Tasks::Serializer.project(project))
  end

  private

  def visible_space_ids
    access.visible_spaces.select(:id)
  end

  def find_project!
    project = Tasks::Project.includes(:status, :priority, :owner, :members, :space).find_by(id: params[:id])
    not_found!('project') unless project && access.can_view_space?(project.space)
    project
  end

  def project_params
    p = params.require(:project).permit(:name, :icon, :status_id, :priority_id, :owner_id, :start_date, :due_date,
                                        :position, :template_id)
    p[:body] = permitted_json(:project)&.dig('body') if params[:project].key?(:body)
    p[:custom_fields] = permitted_json(:project)&.dig('custom_fields') || {} if params[:project].key?(:custom_fields)
    p.delete(:template_id)
    p
  end

  def validated_fields(space, values)
    result = Tasks::CustomFields::Validator.new(space, :project).call(values || {})
    raise Tasks::TaskWriter::Error.new(result.errors.to_sentence) if result.errors.any?

    result.values
  end

  def sync_members(project)
    return unless params[:project]&.key?(:member_ids)

    ids = Array(params[:project][:member_ids]).compact_blank
    project.memberships.where.not(user_id: ids).delete_all
    (ids - project.memberships.pluck(:user_id)).each { |uid| project.memberships.create!(user_id: uid) }
  end
end
