# frozen_string_literal: true

class Api::V1::Tasks::CommentsController < Api::V1::Tasks::BaseController
  before_action :load_task

  def index
    comments = @task.comments.includes(:author, files_attachments: :blob).order(:created_at)
    success_response(data: comments.map { |c| Tasks::Serializer.comment(c) })
  end

  def create
    comment = @task.comments.new(author: Current.user, parent_id: params[:parent_id].presence,
                                 body: permitted_json(:body))
    Array(params[:files]).each { |f| comment.files.attach(f) }
    return unprocessable(comment) unless comment.save

    @task.follow!(Current.user)
    Tasks::Mentions.process(comment, @task, Current.user)
    Tasks::Notifier.commented(comment, Current.user)
    success_response(data: Tasks::Serializer.comment(comment), status: :created)
  end

  def update
    comment = @task.comments.find(params[:id])
    raise Pundit::NotAuthorizedError, query: 'update?', record: comment unless comment.author_id == Current.user.id
    return unprocessable('comentário removido') if comment.deleted?

    comment.assign_attributes(body: permitted_json(:body), edited_at: Time.current)
    return unprocessable(comment) unless comment.save

    Tasks::Mentions.process(comment, @task, Current.user)
    success_response(data: Tasks::Serializer.comment(comment))
  end

  def destroy
    comment = @task.comments.find(params[:id])
    unless comment.author_id == Current.user.id || access.at_least?(@task.space, :admin)
      raise Pundit::NotAuthorizedError, query: 'destroy?', record: comment
    end

    comment.soft_delete!
    success_response(data: Tasks::Serializer.comment(comment))
  end

  private

  def load_task
    @task = find_task!(params[:item_id])
  end
end
