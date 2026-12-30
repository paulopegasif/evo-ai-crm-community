# frozen_string_literal: true

# Gestão de tarefas e projetos, desenhada dentro de `namespace :api / :v1` (config/routes.rb).
# Com TASKS_ENABLED desligada a constraint não casa e a resposta é 404.
# As rotas legadas das tarefas de card (pipeline_items/:id/tasks, pipeline_tasks/:id) ficam
# em config/routes.rb e não dependem da flag.
constraints(TasksEnabledConstraint) do
  namespace :tasks do
    get 'my', to: 'my_tasks#index'
    get 'search', to: 'search#index'
    get 'link_types', to: 'links#types'

    resources :spaces, only: %i[index show create update destroy] do
      member do
        post :join
        post :leave
        post :unarchive
        get :dashboard
      end
      resources :members, controller: 'space_members', only: %i[index create update destroy]
      resources :statuses, controller: 'statuses', only: %i[index create update destroy] do
        collection { post :reorder }
      end
      resources :priorities, controller: 'priorities', only: %i[index create update destroy] do
        collection { post :reorder }
      end
      resources :fields, controller: 'field_definitions', only: %i[index create update destroy] do
        collection { post :reorder }
      end
      resources :views, controller: 'views', only: %i[index create update destroy]
      resources :templates, controller: 'templates', only: %i[index show create update destroy] do
        member { post :instantiate }
      end
    end

    resources :projects, only: %i[index show create update destroy] do
      member do
        post :unarchive
      end
    end

    resources :items, controller: 'items', only: %i[index show create update destroy] do
      collection do
        post :bulk
      end
      member do
        post :move
        post :reorder
        post :complete
        get :subtasks
        post 'followers', action: :follow
        delete 'followers', action: :unfollow
      end
      resources :dependencies, controller: 'dependencies', only: %i[create destroy]
      resources :links, controller: 'links', only: %i[index create destroy]
      resources :comments, controller: 'comments', only: %i[index create update destroy]
      resources :attachments, controller: 'attachments', only: %i[index create destroy]
      resources :activities, controller: 'activities', only: %i[index]
    end
  end
end
