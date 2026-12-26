require 'time'

module RedmineViewCustomize
  class ViewHook < Redmine::Hook::ViewListener
    def view_layouts_base_html_head(context={})
      # The request path is deliberately not written into the page: it can hold tokens (GEOxyz, 2026-10-12).
      html = +"\n"
      html << stylesheet_link_tag("view_customize", plugin: "view_customize")
      html << "<script type=\"text/javascript\">\n//<![CDATA[\n"
      html << "ViewCustomize = { context: #{create_view_customize_context(context).to_json} };"
      html << "\n//]]>\n</script>\n"

      html << create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_HTML_HEAD, head_and_body_top_customizes(context).first)

      return html
    end

    # What of "Head of all pages" does not belong in a <head>, as the first thing in the body.
    def view_layouts_base_body_top(context={})
      context[:request].env['view_customize.body_top'] = true if context[:request].respond_to?(:env)

      return "\n" + create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_HTML_HEAD, head_and_body_top_customizes(context).last)
    end

    def view_layouts_base_body_bottom(context={})
      html = +"\n"
      # A plugin's own layout can lack the body top hook; its page still gets the code.
      if context[:request].respond_to?(:env) && !context[:request].env['view_customize.body_top']
        html << create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_HTML_HEAD, head_and_body_top_customizes(context).last)
      end
      return html << create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_HTML_BOTTOM)
    end

    def view_issues_form_details_bottom(context={})

      return "\n" + create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_ISSUE_FORM)
    end

    def view_issues_show_details_bottom(context={})

      issue = {
        "id" => context[:issue].id,
        "author" => {
          "id" => context[:issue].author.id,
          "name" => context[:issue].author.name
        },
        "totalEstimatedHours" => context[:issue].total_estimated_hours,
        "totalSpentHours" => context[:issue].total_spent_hours
      }

      if context[:issue].last_updated_by.present?
        issue["lastUpdatedBy"] = {
          "id" => context[:issue].last_updated_by.id,
          "name" => context[:issue].last_updated_by.name
        }
      end

      html = +"\n<script type=\"text/javascript\">\n//<![CDATA[\n"
      html << "ViewCustomize.context.issue = #{issue.to_json};"
      html << "\n//]]>\n</script>\n"

      html << create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_ISSUE_SHOW)

      return html
    end
    
    def view_issues_context_menu_end(context={})
      return "\n" + create_view_customize_html(context, ViewCustomize::INSERTION_POSITION_ISSUES_CONTEXT_MENU)
    end 

    private

    def create_view_customize_html(context, insertion_position, items = match_customize(context, insertion_position))

      view_customize_html_parts = items.map {|item|
        to_html(item)
      }
      return view_customize_html_parts.join("\n").html_safe + "\n"

    end

    # A browser closes the head at the first text or body element and reads everything after it as
    # body. So that customization and the ones after it go to the top of the body, in the same order.
    def head_and_body_top_customizes(context)
      items = match_customize(context, ViewCustomize::INSERTION_POSITION_HTML_HEAD)
      html = +""
      first_of_body = 0
      state = :head
      items.each_with_index do |item, index|
        # Read together: one customization can open an element that a later one closes. Those stay together.
        first_of_body = index if state == :head
        html << to_html(item) << "\n"
        state = state_after(html) if item.is_html? || state == :open
        return [items.take(first_of_body), items.drop(first_of_body)] if state == :body
      end

      [items, []]
    end

    # Decided by the HTML parser, as in the browser: is the page after this HTML still in the head,
    # in an element (or comment) that is not closed yet, or in the body?
    def state_after(html)
      document = Nokogiri::HTML5.parse("<!DOCTYPE html><head>#{html}<meta id=\"view-customize-end\">",
                                       :parse_noscript_content_as_text => true, :max_tree_depth => -1, :max_attributes => -1)
      body = document.at('body')
      # A frameset takes the place of the body
      return :body if body.nil? || body.attributes.any? || !body.children.all?(&:blank?)

      document.at_css('head > meta#view-customize-end') ? :head : :open
    end

    def match_customize(context, insertion_position)
      path = Redmine::CodesetUtil.replace_invalid_utf8(context[:request].path_info)
      project = context[:project].identifier if context[:project]

      customizes(context).select {|item| target_customize?(path, project, insertion_position, item)}
    end

    # Loaded once per request and shared by all insertion points (head, form, issue, context menu, bottom).
    def customizes(context)
      env = context[:request].env if context[:request].respond_to?(:env)
      return ViewCustomize.order(:id).to_a if env.nil?

      env['view_customize.customizes'] ||= ViewCustomize.order(:id).to_a
    end

    def target_customize?(path, project, insertion_position, item)
      return false unless item.available?
      return false unless insertion_position.nil? || item.insertion_position == insertion_position

      if item.path_pattern.present?
        return false unless path =~ Regexp.new(item.path_pattern)
      end

      if item.project_pattern.present?
        return false unless project.present?
        return false unless project =~ Regexp.new(item.project_pattern)
      end

      return true
    end

    # True when an enabled customization that applies to this page (any insertion position) uses the API key
    def api_key_wanted?(context)
      path = Redmine::CodesetUtil.replace_invalid_utf8(context[:request].path_info)
      project = context[:project].identifier if context[:project]

      customizes(context).any? {|item| item.use_api_key && target_customize?(path, project, nil, item)}
    end

    def to_html(view_customize)
      
      html = "<!-- view customize id:#{view_customize.id} -->\n"

      if view_customize.is_javascript?
        html << "<script type=\"text/javascript\">\n//<![CDATA[\n"
        html << view_customize.code
        html << "\n//]]>\n</script>"
      elsif view_customize.is_css?
        html << "<style type=\"text/css\">\n"
        html << view_customize.code
        html << "\n</style>"
      elsif view_customize.is_html?
        html << view_customize.code
      end

      return html
    end

    def create_view_customize_context(view_hook_context)

      user = User.current

      # The key only goes into the page where an active customization asks for it (use_api_key)
      api_key_wanted = user.logged? && api_key_wanted?(view_hook_context)

      if api_key_wanted and Setting.plugin_view_customize[:create_api_access_key] == "1" and user.api_token.nil?
        # Create API access key
        user.api_key
      end

      context = {
        "user" => {
          "id" => user.id,
          "login" => user.login,
          "admin" => user.admin?,
          "firstname" => user.firstname,
          "lastname" => user.lastname,
          "mail" => user.mail,
          "lastLoginOn" => (user.last_login_on.iso8601 unless user.last_login_on.nil?),
          "groups" => user.groups.map {|group| { "id" => group.id, "name" => group.name }},
          "apiKey" => (user.api_token.value if api_key_wanted && !user.api_token.nil?),
          # Only the user custom fields the user may see, as core's my/account API does (GEOxyz, 2026-10-12)
          "customFields" => user.visible_custom_field_values.map {|field| { "id" => field.custom_field.id, "name" => field.custom_field.name, "value" => field.value }}
        }
      }

      project = view_hook_context[:project]
      if project
        context["project"] = {
          "id" => project.id,
          "identifier" => project.identifier,
          "name" => project.name,
          "roles" => user.roles_for_project(project).map {|role| { "id" => role.id, "name" => role.name }},
          # Only include custom field values which are visible to the current user
          "customFields" => project.visible_custom_field_values().map {|field| { "id" => field.custom_field.id, "name" => field.custom_field.name, "value" => field.value }}
        }
      end

      return context
    end
  end
end
