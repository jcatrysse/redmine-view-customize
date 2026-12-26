# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ViewCustomizeHeadTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :enabled_modules

  def setup
    ViewCustomize.delete_all
  end

  def create(type, code)
    ViewCustomize.create!(:code => code, :customize_type => type, :path_pattern => '', :project_pattern => '',
                          :insertion_position => ViewCustomize::INSERTION_POSITION_HTML_HEAD, :comments => '')
  end

  def page
    Nokogiri::HTML5(response.body)
  end

  def test_the_head_keeps_what_belongs_there_and_the_rest_opens_the_body
    create('html', '<meta name="vc-meta" content="1">')
    create('javascript', 'var vcFirst = 1;')
    create('html', '<div id="vc-banner">banner</div>')
    create('javascript', 'document.getElementById("vc-banner").title = "seen";')

    get '/projects'
    assert_response :success

    head, body = response.body.split('</head>', 2)
    assert_includes head, 'vc-meta'
    assert_includes head, 'vcFirst'
    assert_not_includes head, 'vc-banner'
    # what follows it in the list still follows it on the page, before the page itself
    assert_equal 'vc-banner', page.at_css('body > *')['id']
    assert_operator body.index('<div id="vc-banner">'), :<, body.index('.title = "seen"')
    assert_operator body.index('.title = "seen"'), :<, body.index('id="wrapper"')
  end

  def test_an_element_opened_in_one_customization_and_closed_in_the_next_leaves_the_page_whole
    create('html', '<style>')
    create('html', 'p { color: red }</style><div id="vc-banner">banner</div>')

    get '/projects'
    assert_response :success

    assert_includes page.at_css('body')['class'], 'controller-projects'
    assert_equal %w(style div), page.css('body > *').first(2).map(&:name)
    assert page.at_css('body > #wrapper')
  end
end
