class PipelineTaskMailer < ApplicationMailer
  def task_assigned(task, assignee = task.assignees.first)
    @task = task
    @assignee = assignee
    @pipeline_item = task.pipeline_item
    @conversation = task.conversation
    @contact = task.contact
    @account_name = brand_name

    return if @assignee.blank?

    subject = I18n.t('pipeline_task_mailer.task_assigned.subject',
                     account_name: @account_name,
                     task_title: @task.title)

    mail(to: @assignee.email, subject: subject)
  end

  def task_due_soon(task, assignee = task.assignees.first)
    @task = task
    @assignee = assignee
    @pipeline_item = task.pipeline_item
    @conversation = task.conversation
    @contact = task.contact
    @account_name = brand_name

    return if @assignee.blank?

    subject = I18n.t('pipeline_task_mailer.task_due_soon.subject',
                     account_name: @account_name,
                     task_title: @task.title)

    mail(to: @assignee.email, subject: subject)
  end

  def task_overdue(task, assignee = task.assignees.first)
    @task = task
    @assignee = assignee
    @pipeline_item = task.pipeline_item
    @conversation = task.conversation
    @contact = task.contact
    @account_name = brand_name

    return if @assignee.blank?

    subject = I18n.t('pipeline_task_mailer.task_overdue.subject',
                     account_name: @account_name,
                     task_title: @task.title)

    mail(to: @assignee.email, subject: subject)
  end

  private

  def brand_name
    GlobalConfig.get('BRAND_NAME')['BRAND_NAME'] || 'Evo CRM'
  end
end
