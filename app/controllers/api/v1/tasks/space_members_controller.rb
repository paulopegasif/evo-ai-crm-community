# frozen_string_literal: true

class Api::V1::Tasks::SpaceMembersController < Api::V1::Tasks::BaseController
  before_action :load_space

  def index
    members = @space.memberships.includes(:user).order(:created_at)
    success_response(data: members.map { |m| Tasks::Serializer.member(m) })
  end

  def create
    require_role!(@space, :admin)
    user = User.find(params.require(:user_id))
    member = @space.memberships.find_or_initialize_by(user: user)
    member.role = params[:role].presence || member.role || :member
    member.save!
    success_response(data: Tasks::Serializer.member(member), status: :created)
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def update
    require_role!(@space, :admin)
    member = @space.memberships.find(params[:id])
    member.update!(role: params.require(:role))
    success_response(data: Tasks::Serializer.member(member))
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def destroy
    member = @space.memberships.find(params[:id])
    require_role!(@space, :admin) unless member.user_id == Current.user.id
    member.destroy!
    success_response(data: { deleted: true })
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end
end
