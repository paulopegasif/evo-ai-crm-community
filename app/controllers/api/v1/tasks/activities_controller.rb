# frozen_string_literal: true

class Api::V1::Tasks::ActivitiesController < Api::V1::Tasks::BaseController
  def index
    task = find_task!(params[:item_id])
    success_response(data: task.activities.includes(:actor).map { |a| Tasks::Serializer.activity(a) })
  end
end
