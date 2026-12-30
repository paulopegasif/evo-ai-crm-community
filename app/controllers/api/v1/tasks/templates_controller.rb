# frozen_string_literal: true

class Api::V1::Tasks::TemplatesController < Api::V1::Tasks::BaseController
  before_action :load_space

  def index
    templates = @space.templates.order(:kind, :name)
    templates = templates.where(kind: params[:kind]) if params[:kind].present?
    success_response(data: templates.map { |t| Tasks::Serializer.template(t, full: true) })
  end

  def show
    success_response(data: Tasks::Serializer.template(@space.templates.find(params[:id]), full: true))
  end

  def create
    kind = params.dig(:template, :kind).presence || 'task'
    require_role!(@space, kind == 'project' ? :admin : :member)
    template = @space.templates.new(template_params.merge(kind: kind, created_by: Current.user))
    return unprocessable(template) unless template.save

    success_response(data: Tasks::Serializer.template(template, full: true), status: :created)
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def update
    template = @space.templates.find(params[:id])
    require_role!(@space, template.kind_project? ? :admin : :member)
    return unprocessable(template) unless template.update(template_params)

    success_response(data: Tasks::Serializer.template(template, full: true))
  end

  def destroy
    template = @space.templates.find(params[:id])
    require_role!(@space, template.kind_project? ? :admin : :member)
    template.destroy!
    success_response(data: { deleted: true })
  end

  # Cria a tarefa (ou o projeto) a partir do template.
  def instantiate
    require_role!(@space, :member)
    template = @space.templates.find(params[:id])
    overrides = permitted_json(:overrides) || {}
    instantiator = Tasks::TemplateInstantiator.new(template, Current.user)
    if template.kind_project?
      result = instantiator.instantiate_project(overrides)
      project = result.record
      success_response(data: Tasks::Serializer.project(project.reload, stats: Tasks::ProjectStats.for([project])[project.id]),
                       meta: { warnings: result.warnings }, status: :created)
    else
      result = instantiator.instantiate_task(overrides)
      task = ::Task.includes(*task_includes).find(result.record.id)
      success_response(data: Tasks::Serializer.task(task), meta: { warnings: result.warnings }, status: :created)
    end
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end

  def template_params
    p = params.require(:template).permit(:name, :description, :is_default)
    p[:payload] = permitted_json(:template)&.dig('payload') || {} if params[:template].key?(:payload)
    p
  end
end
