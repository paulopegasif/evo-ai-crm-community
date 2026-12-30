# frozen_string_literal: true

# Visões salvas (tasks/views): pessoais (só o autor) ou compartilhadas (todos do espaço).
class Api::V1::Tasks::ViewsController < Api::V1::Tasks::BaseController
  before_action :load_space

  def index
    views = @space.views.where(shared: true).or(@space.views.where(owner_id: Current.user.id)).order(:position, :created_at)
    success_response(data: views.map { |v| Tasks::Serializer.view(v) })
  end

  def create
    require_role!(@space, :member)
    view = @space.views.new(view_params.merge(owner: Current.user))
    view.shared = false if view.shared && !access.at_least?(@space, :member)
    return unprocessable(view) unless view.save

    success_response(data: Tasks::Serializer.view(view), status: :created)
  end

  def update
    view = find_view!
    return unprocessable(view) unless view.update(view_params)

    success_response(data: Tasks::Serializer.view(view))
  end

  def destroy
    view = find_view!
    return unprocessable('a visão padrão não pode ser excluída') if view.is_default?

    view.destroy!
    success_response(data: { deleted: true })
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end

  # Visão pessoal de outra pessoa → 404; compartilhada só o autor ou admin do espaço altera.
  def find_view!
    view = @space.views.find_by(id: params[:id])
    not_found!('view') if view.nil? || (!view.shared && view.owner_id != Current.user.id)
    if view.owner_id != Current.user.id && !access.at_least?(@space, :admin)
      raise Pundit::NotAuthorizedError, query: 'update?', record: view
    end

    view
  end

  def view_params
    p = params.require(:view).permit(:name, :view_type, :shared, :position, :project_id)
    p[:config] = permitted_json(:view)&.dig('config') || {} if params[:view].key?(:config)
    p
  end
end
