# frozen_string_literal: true

module Tasks
  # Serialização da API nova (api/v1/tasks/*). Os chamadores pré-carregam as associações;
  # contadores de listas vêm de Tasks::ListExtras (sem N+1).
  module Serializer
    module_function

    def user(u)
      return nil if u.nil?

      { id: u.id, name: u.name, display_name: u.try(:display_name), email: u.email, avatar_url: u.try(:avatar_url) }
    end

    def status(s)
      return nil if s.nil?

      { id: s.id, name: s.name, color: s.color, category: s.category, position: s.position, is_default: s.is_default,
        scope: s.scope }
    end

    def priority(p)
      return nil if p.nil?

      { id: p.id, name: p.name, color: p.color, weight: p.weight, key: p.key, position: p.position }
    end

    def field(f)
      { id: f.id, name: f.name, target: f.target, field_type: f.field_type, options: f.options, position: f.position }
    end

    def space(s, role: nil, stats: nil, full: false)
      out = { id: s.id, name: s.name, icon: s.icon, color: s.color, description: s.description, prefix: s.prefix,
              visibility: s.visibility, is_default: s.is_default, archived_at: s.archived_at&.iso8601,
              position: s.position, my_role: role }
      out[:stats] = stats if stats
      if full
        out[:statuses] = s.statuses.map { |st| status(st) }
        out[:priorities] = s.priorities.map { |pr| priority(pr) }
        out[:fields] = s.field_definitions.map { |f| field(f) }
      end
      out
    end

    def member(m)
      { id: m.id, user: user(m.user), role: m.role, created_at: m.created_at.iso8601 }
    end

    def project(p, stats: nil, full: false)
      out = { id: p.id, space_id: p.space_id, name: p.name, icon: p.icon, status: status(p.status),
              status_category: Tasks::CATEGORIES.key(p.status_category.to_i)&.to_s, priority: priority(p.priority), owner: user(p.owner),
              start_date: p.start_date&.iso8601, due_date: p.due_date&.iso8601, custom_fields: p.custom_fields,
              archived_at: p.archived_at&.iso8601, position: p.position, lock_version: p.lock_version,
              created_at: p.created_at.iso8601, updated_at: p.updated_at.iso8601,
              members: p.members.map { |u| user(u) } }
      out[:stats] = stats if stats
      if full
        out[:body] = p.body
      end
      out
    end

    # extras: { subtasks: {total:, done:}, blocked: bool, comments: n, attachments: n }
    def task(t, extras: nil, full: false)
      out = {
        id: t.id, reference: t.reference, number: t.number, space_id: t.space_id, project_id: t.project_id,
        parent_task_id: t.parent_task_id, pipeline_item_id: t.pipeline_item_id, depth: t.depth, position: t.position,
        title: t.title, status: status(t.status), status_category: t.status_category,
        priority: priority(t.priority), task_type: t.task_type,
        assignees: t.assignees.map { |u| user(u) }, requester: user(t.requester), created_by: user(t.created_by),
        start_date: t.start_date&.iso8601, due_date: t.due_date&.iso8601, all_day: t.all_day,
        estimate_hours: t.estimate_hours&.to_f, custom_fields: t.custom_fields, recurrence: t.recurrence,
        completed_at: t.completed_at&.iso8601, created_at: t.created_at.iso8601, updated_at: t.updated_at.iso8601,
        overdue: t.overdue?, lock_version: t.lock_version, has_body: t.body_text.present?
      }
      out.merge!(extras) if extras
      return out unless full

      out.merge(
        body: t.body,
        due_after_parent: t.due_after_parent?,
        project: t.project && { id: t.project.id, name: t.project.name, icon: t.project.icon },
        space: { id: t.space.id, name: t.space.name, prefix: t.space.prefix, icon: t.space.icon, color: t.space.color },
        parent: t.parent_task && { id: t.parent_task.id, reference: t.parent_task.reference, title: t.parent_task.title },
        followers: t.followers.map { |u| user(u) },
        blockers: t.blockers.includes(:status, :space).map { |b| task_ref(b) },
        blocking: t.blocking.includes(:status, :space).map { |b| task_ref(b) },
        blocked: t.blockers.any?(&:open?),
        links: t.links.includes(:linkable).filter_map { |l| link(l) },
        pipeline_item: t.pipeline_item && { id: t.pipeline_item.id, pipeline_id: t.pipeline_item.pipeline_id,
                                            title: t.pipeline_item.try(:display_name) || t.pipeline_item.contact&.name },
        attachments: t.files.map { |f| attachment(f) },
        template_id: t.template_id
      )
    end

    def task_ref(t)
      { id: t.id, reference: t.reference, title: t.title, status: status(t.status), status_category: t.status_category }
    end

    def link(l)
      return nil if l.linkable.nil?

      { id: l.id, linkable_type: l.linkable_type, linkable_id: l.linkable_id,
        label: Tasks::LinkRegistry.label_for(l.linkable), path: Tasks::LinkRegistry.path_for(l.linkable) }
    end

    def attachment(file)
      { id: file.id, filename: file.filename.to_s, byte_size: file.byte_size, content_type: file.content_type,
        url: Rails.application.routes.url_helpers.rails_blob_path(file, only_path: true),
        created_at: file.created_at.iso8601 }
    end

    def comment(c)
      { id: c.id, task_id: c.task_id, parent_id: c.parent_id, author: user(c.author),
        body: c.deleted? ? nil : c.body, deleted: c.deleted?, edited_at: c.edited_at&.iso8601,
        created_at: c.created_at.iso8601, attachments: c.deleted? ? [] : c.files.map { |f| attachment(f) } }
    end

    def activity(a)
      { id: a.id, action: a.action, actor: user(a.actor), changes: a.changes_data, created_at: a.created_at.iso8601 }
    end

    def view(v)
      { id: v.id, space_id: v.space_id, project_id: v.project_id, owner_id: v.owner_id, name: v.name,
        view_type: v.view_type, shared: v.shared, is_default: v.is_default, config: v.config, position: v.position }
    end

    def template(t, full: false)
      out = { id: t.id, space_id: t.space_id, kind: t.kind, name: t.name, description: t.description,
              is_default: t.is_default, created_at: t.created_at.iso8601 }
      out[:payload] = t.payload if full
      out
    end
  end
end
