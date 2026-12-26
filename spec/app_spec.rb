require 'tmpdir'
require_relative '../lib/app'

RSpec.describe RubWiki2::App, type: :feature do
  let!(:app) do
    Class.new(described_class) do
      set :wikiname, 'Test Wiki'
      set :frontpage, 'Welcome'
      set :slack, false
    end
  end

  let!(:page) { Capybara::Session.new(:rack_test, app) }

  around do |example|
    Dir.mktmpdir('rubwiki2-spec') do |path|
      system('git', 'init', '--quiet', path, exception: true)
      File.write(File.join(path, 'Welcome.md'), <<~MARKDOWN)
        # Welcome to the wiki

        This page contains **bold text** and a [link](https://example.com/).

        [Welcome]() and [root link](/Welcome).

        ## 日本語

        A soft line
        break and some ~~old text~~.

        - [x] Done
        - [ ] Pending

        <input type="text" disabled><input type="checkbox">
      MARKDOWN
      system('git', '-C', path, 'add', 'Welcome.md', exception: true)
      system('git', '-C', path,
             '-c', 'user.name=Test Author', '-c', 'user.email=test@example.com',
             'commit', '--quiet', '--no-gpg-sign', '-m', 'Add welcome page', exception: true)

      app.set :git_repo_path, path
      example.run
    end
  end

  it 'renders a Markdown page from the wiki repository as HTML' do
    visit '/Welcome'

    expect(page.status_code).to eq(200)
    expect(page.response_headers['content-type']).to include('text/html')
    expect(page).to have_title('Welcome | Test Wiki')

    within '#content-html' do
      expect(page).to have_css('h1.title', text: 'Welcome', exact_text: true)
      expect(page).to have_css('h1#welcome-to-the-wiki', text: 'Welcome to the wiki')
      expect(page).to have_css('p strong', text: 'bold text')
      expect(page).to have_link('link', href: 'https://example.com/')
      expect(page).to have_link('Welcome', href: 'http://www.example.com/Welcome')
      expect(page).to have_link('root link', href: 'http://www.example.com/Welcome')
    end
  end

  it 'renders GFM heading IDs, strikethrough, and disabled task checkboxes' do
    visit '/Welcome'

    within '#content-html' do
      expect(page).to have_css('h2[id="日本語"]', text: '日本語')
      expect(page).to have_css('p del', text: 'old text')
      expect(page).to have_no_css('p br')
      expect(page).to have_css('li input[type="checkbox"][disabled][checked]', count: 1)
      expect(page).to have_css('li input[type="checkbox"][disabled]:not([checked])', count: 1)
      expect(page).to have_css('input', count: 2)
    end
  end

  it 'renders one row per diff line in page and directory views' do
    path = app.settings.git_repo_path
    file = File.join(path, 'Welcome.md')
    repo = Rugged::Repository.new(path)
    changes = [
      ['Prepare diff', "  日本語\nold <b>\n\nbefore"],
      ['Update page', "  日本語\nnew & <b>\n\nafter"]
    ]
    from, to = changes.map do |message, content|
      File.write(file, content)
      system('git', '-C', path,
             '-c', 'user.name=Test Author', '-c', 'user.email=test@example.com',
             'commit', '--quiet', '--no-gpg-sign', '-am', message, exception: true)
      repo.head.target.tree.oid
    end

    request = Rack::MockRequest.new(app)
    ['/', '/Welcome'].each do |route|
      uri = "#{route}?diff&from=#{from}&to=#{to}"
      response = request.get(uri, 'REQUEST_URI' => uri)

      expect(response.status).to eq(200)
      diff = Nokogiri::HTML(response.body).at_css('#content-html pre')
      expect(diff.text).to eq("  @@ -1,4 +1,4 @@\n    日本語\n- old <b>\n+ new & <b>\n  \n- before\n+ after\n")
      expect(diff.css('code.diff-addition').map(&:text)).to eq(["+ new & <b>\n", "+ after\n"])
      expect(diff.css('code.diff-deletion').map(&:text)).to eq(["- old <b>\n", "- before\n"])
      expect(diff.css('b')).to be_empty
    end
  end

  it 'serves the stylesheet as CSS' do
    visit '/css/style.css'

    expect(page.status_code).to eq(200)
    expect(page.response_headers['content-type']).to include('text/css')
    expect(page.body).to eq(File.read(File.join(app.public_folder, 'css/style.css')))
  end
end
