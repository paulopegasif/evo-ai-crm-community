# frozen_string_literal: true

class Api::V1::Tasks::SpacesController < Api::V1::Tasks::BaseController
  def index
    spaces = access.visible_spaces.includes(:statuses, :priorities, :field_definitions).ordered
    spaces = spaces.active unless params[:archived] == 'true'
    member_ids = Tasks::SpaceMember.where(user_id: Current.user.id).pluck(:space_id).to_set
    counts = ::Task.where(space_id: spaces.map(&:id)).open_tasks.group(:space_id).count
    success_response(data: spaces.map do |s|
      Tasks::Serializer.space(s, role: access.role_for(s), full: true,
                                 stats: { open_tasks: counts.fetch(s.id, 0), joined: member_ids.include?(s.id) })
    end)
  end

  def show
    space = find_space!(params[:id])
    stats = { open_tasks: space.tasks.open_tasks.count,
              joined: Tasks::SpaceMember.exists?(space_id: space.id, user_id: Current.user.id) }
    success_response(data: Tasks::Serializer.space(space, role: access.role_for(space), full: true, stats: stats))
  end

  def create
    # Qualquer usuário da conta cria um espaço e vira admin dele.
    space = Tasks::Space.new(space_params.merge(created_by: Current.user))
    Tasks::Space.transaction do
      space.save!
      space.seed_defaults!
      space.memberships.create!(user: Current.user, role: :admin)
    end
    success_response(data: Tasks::Serializer.space(space.reload, role: access.role_for(space), full: true), status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def update
    space = find_space!(params[:id])
    require_role!(space, :admin)
    return unprocessable(space) unless space.update(space_params)

    success_response(data: Tasks::Serializer.space(space, role: access.role_for(space), full: true))
  end

  # Espaço com tarefas é arquivado; sem tarefas, excluído. O "Comercial" não sai.
  def destroy
    space = find_space!(params[:id])
    require_role!(space, :admin)
    return unprocessable('o espaço padrão não pode ser arquivado') if space.is_default?

    if space.tasks.exists? || space.projects.exists?
      space.update!(archived_at: Time.current)
      success_response(data: { archived: true })
    else
      space.destroy!
      success_response(data: { deleted: true })
    end
  end

  def unarchive
    space = Tasks::Space.find_by(id: params[:id])
    not_found!('space') unless space && access.can_view_space?(space)
    require_role!(space, :admin)
    space.update!(archived_at: nil)
    success_response(data: Tasks::Serializer.space(space, role: access.role_for(space), full: true))
  end

  def join
    space = find_space!(params[:id])
    return unprocessable('só é possível entrar em espaços abertos') unless space.visibility_open?

    Tasks::SpaceMember.find_or_create_by!(space: space, user: Current.user) { |m| m.role = :member }
    success_response(data: Tasks::Serializer.space(space, role: access.role_for(space), full: true))
  end

  def leave
    space = find_space!(params[:id])
    Tasks::SpaceMember.where(space: space, user: Current.user).delete_all
    success_response(data: { left: true })
  end

  def dashboard
    space = find_space!(params[:id])
    success_response(data: Tasks::Dashboard.new(space, Current.user).call)
  end

  private

  def space_params
    params.require(:space).permit(:name, :icon, :color, :description, :prefix, :visibility, :position)
  end
end
