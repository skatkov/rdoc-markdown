# frozen_string_literal: true

require_relative "test_helper"

require "rdoc/rdoc"
require "rdoc/markdown"

class TestPathHelpers < Minitest::Test
  cover "RDoc::Generator::Markdown#emit_pagefiles"
  cover "RDoc::Generator::Markdown.strip_yaml_frontmatter"
  cover "RDoc::Generator::Markdown.yaml_frontmatter?"
  cover "RDoc::Generator::Markdown#initialize"
  cover "RDoc::Generator::Markdown::Paths*"

  def pages_root
    File.join(__dir__, "data/pages")
  end

  def generate_docs(files:, title:, root: nil)
    dir = File.join(stable_tmpdir("generate-docs"), "out")

    options = RDoc::Options.new
    options.setup_generator("markdown")
    options.verbosity = 0
    options.files = Array(files)
    options.op_dir = dir
    options.title = title
    options.root = root if root

    yield options if block_given?

    RDoc::RDoc.new.document(options)
    dir
  end

  def generate_from_store(store:, root: nil)
    dir = stable_tmpdir("generate-from-store")
    generator = RDoc::Generator::Markdown.new(store, generator_options(op_dir: dir, root: root))
    generator.generate
    dir
  end

  def test_turn_to_path_writes_nested_namespaces_to_nested_paths
    dir = generate_docs(files: File.join(__dir__, "data/namespaced_example.rb"), title: "namespaced test title")

    assert File.exist?(File.join(dir, "Ocean.md"))
    assert File.exist?(File.join(dir, "Ocean/Deep.md"))
    assert File.exist?(File.join(dir, "Ocean/Deep/Salmon.md"))
  end

  def test_page_output_path_rewrites_page_filenames_and_preserves_directories
    files = Dir[File.join(pages_root, "**/*.rdoc")]
    dir = generate_docs(files: files, title: "page test title", root: pages_root)

    assert File.exist?(File.join(dir, "README_rdoc.md"))
    assert File.exist?(File.join(dir, "guides/getting_started_rdoc.md"))

    entries = index_entries(dir)

    assert_includes entries, ["README.rdoc", "File", "README_rdoc.md"]
    assert_includes entries, ["guides/getting.started.rdoc", "File", "guides/getting_started_rdoc.md"]
  end

  def test_generator_copies_markdown_pages_unchanged
    source = <<~MARKDOWN.chomp
      # Commandline

      ```sh
      $ reverse_markdown file.html > file.md
      $ cat file.html | reverse_markdown > file.md
      ````
    MARKDOWN
    guide = "# Guide\n\nPreserved exactly."
    _workspace, root = project_fixture(
      "raw-markdown-page",
      "docs/README.MD" => source,
      "docs/guides/README.MD" => "# Guides",
      "docs/GUIDE.MARKDOWN" => guide,
      "docs/cache.html.md" => "# Cache",
      "docs/links.rdoc" => "{Readme}[README_MD.html] {Guide}[GUIDE_MARKDOWN.html]"
    )

    files = %w[README.MD guides/README.MD GUIDE.MARKDOWN cache.html.md links.rdoc].map { |name| File.join("docs", name) }
    dir = Dir.chdir(root) { generate_docs(files: files, title: "raw markdown", root: ".") }

    assert_equal source, File.binread(File.join(dir, "docs/README.MD"))
    assert_equal guide, File.binread(File.join(dir, "docs/GUIDE.MARKDOWN"))
    assert_equal "[Readme](README.MD) [Guide](GUIDE.MARKDOWN)\n",
      File.read(File.join(dir, "docs/links_rdoc.md"))
    assert_includes index_entries(dir), ["docs/README.MD", "File", "docs/README.MD"]
    assert_includes index_entries(dir), ["docs/guides/README.MD", "File", "docs/guides/README.MD"]
    assert_includes index_entries(dir), ["docs/cache.html.md", "File", "docs/cache.html.md"]
  end

  def test_generator_strips_leading_yaml_frontmatter_from_markdown_pages
    fixtures = {
      "docs/frontmatter.md" => "--- \nlabel: series_nav\n\nicon: code\nredirect_from:\n  - /old/\n--- \n \n# Series Nav\nBody.\n",
      "docs/tight.md" => "---\na: 1\n---\n# Tight\n",
      "docs/eof.md" => "---\na: 1\n---",
      "docs/empty.md" => "",
      "docs/empty_frontmatter.md" => "---\n---\n# Keep\n",
      "docs/indented_open.md" => "  ---\ntitle: Indented\n---\n# Keep\n",
      "docs/indented_close.md" => "---\ntitle: Indented Close\n  ---\n# Keep\n",
      "docs/indented_first.md" => "---\n  title: Indented\n---\n# Keep\n",
      "docs/leading_blank.md" => "---\n \nkey: value\n---\n# Keep\n",
      "docs/no_key.md" => "---\nplain text\n---\n# Keep\nkey: later\n---\n",
      "docs/prose_colon.md" => "---\nNote about usage: keep\n---\n# Keep\n",
      "docs/unclosed_before_hr.md" => "---\ntitle: Unclosed\n# Real Heading\n---\nAfter\n",
      "docs/leading_colon.md" => "---\n:leading\n---\n# Keep\n",
      "docs/unclosed.md" => "---\ntitle: Unclosed\n# Keep\n"
    }
    _workspace, root = project_fixture("frontmatter-markdown-pages", **fixtures)

    dir = Dir.chdir(root) { generate_docs(files: fixtures.keys, title: "frontmatter", root: ".") }

    assert_equal "# Series Nav\nBody.\n", File.binread(File.join(dir, "docs/frontmatter.md"))
    assert_equal "# Tight\n", File.binread(File.join(dir, "docs/tight.md"))
    assert_equal "", File.binread(File.join(dir, "docs/eof.md"))
    %w[
      empty empty_frontmatter indented_open indented_close indented_first
      leading_blank no_key prose_colon unclosed_before_hr leading_colon unclosed
    ].each do |name|
      path = "docs/#{name}.md"
      assert_equal fixtures.fetch(path), File.binread(File.join(dir, path)), path
    end
  end

  def test_page_output_path_strips_root_basename_prefix_from_page_paths
    store = rdoc_store
    dotted_root = File.expand_path(File.join(stable_tmpdir("root.with.dots"), "pages+v1"))
    relative_store = rdoc_store
    relative_root = "tmp/relative-root-pages"
    rdoc_page(store, relative_name: "pages/guides/install.me.rdoc", comment: "Install me")
    rdoc_page(store, relative_name: File.join(pages_root, "guides/absolute.rdoc"), comment: "Absolute install")
    rdoc_page(store, relative_name: File.join(dotted_root, "guides/dotted.rdoc"), comment: "Dotted root")
    rdoc_page(store, relative_name: "pages+v1/guides/basename.rdoc", comment: "Basename root")
    rdoc_page(
      relative_store,
      relative_name: File.expand_path(File.join(relative_root, "guides/relative.rdoc")),
      comment: "Relative root"
    )

    dir = generate_from_store(store: store, root: pages_root)
    dotted_dir = generate_from_store(store: store, root: dotted_root)
    relative_dir = generate_from_store(store: relative_store, root: relative_root)

    assert File.exist?(File.join(dir, "guides/install_me_rdoc.md"))
    assert File.exist?(File.join(dir, "guides/absolute_rdoc.md"))
    assert File.exist?(File.join(dotted_dir, "guides/dotted_rdoc.md"))
    assert File.exist?(File.join(dotted_dir, "guides/basename_rdoc.md"))
    assert File.exist?(File.join(relative_dir, "guides/relative_rdoc.md"))

    entries = index_entries(dir)

    assert_includes entries, ["guides/install.me.rdoc", "File", "guides/install_me_rdoc.md"]
    assert_includes entries, ["guides/absolute.rdoc", "File", "guides/absolute_rdoc.md"]

    dotted_entries = index_entries(dotted_dir)
    assert_includes dotted_entries, ["guides/dotted.rdoc", "File", "guides/dotted_rdoc.md"]
    assert_includes dotted_entries, ["guides/basename.rdoc", "File", "guides/basename_rdoc.md"]

    relative_entries = index_entries(relative_dir)
    assert_includes relative_entries, ["guides/relative.rdoc", "File", "guides/relative_rdoc.md"]
  end

  def test_generate_writes_page_descriptions_to_markdown_paths
    store = rdoc_store
    rdoc_page(store, relative_name: "./docs/dot.rdoc", comment: "Dot path")
    rdoc_page(store, relative_name: "/docs/absolute.rdoc", comment: "Absolute path")
    rdoc_page(store, relative_name: "../../up/docs/../parent.rdoc", comment: "Parent path")
    rdoc_page(store, relative_name: 'docs\\windows.rdoc', comment: "Windows path")
    rdoc_page(store, relative_name: "guides/intro.rdoc", comment: "= Intro")
    rdoc_page(store, relative_name: "docs/getting_started.rdoc", comment: "= Intro")
    rdoc_page(store, relative_name: "docs/links.rdoc", comment: "{Intro}[guides/intro_rdoc.html#top]")

    dir = generate_from_store(store: store)

    assert_eql "# Intro<a id=\"label-Intro\"></a>\n", File.read(File.join(dir, "docs/getting_started_rdoc.md"))
    assert_eql "[Intro](../guides/intro_rdoc.md#top)\n", File.read(File.join(dir, "docs/links_rdoc.md"))
    assert_eql "Dot path\n", File.read(File.join(dir, "docs/dot_rdoc.md"))
    assert_eql "Absolute path\n", File.read(File.join(dir, "docs/absolute_rdoc.md"))
    assert_eql "Windows path\n", File.read(File.join(dir, "docs/windows_rdoc.md"))
    assert_eql "Parent path\n", File.read(File.join(dir, "up/docs/../parent_rdoc.md"))

    entries = index_entries(dir)
    assert_includes entries, ["docs/dot.rdoc", "File", "docs/dot_rdoc.md"]
    assert_includes entries, ["docs/absolute.rdoc", "File", "docs/absolute_rdoc.md"]
    assert_includes entries.map(&:last), "docs/windows_rdoc.md"
  end

  def test_pages_outside_root_are_written_inside_the_output_directory
    workspace, root = project_fixture("outside-root-pages", "docs/inside.rdoc" => "Inside")
    File.write(File.join(workspace, "notes.md"), "# Notes")
    FileUtils.mkdir_p(File.join(workspace, "shared"))
    File.write(File.join(workspace, "shared", "guide.rdoc"), "Guide")

    dir = Dir.chdir(root) { generate_docs(files: %w[docs/inside.rdoc ../notes.md ../shared/guide.rdoc], title: "outside") }

    assert_equal "# Notes", File.read(File.join(dir, "notes.md"))
    assert_equal "Guide\n", File.read(File.join(dir, "shared/guide_rdoc.md"))
    refute File.exist?(File.join(workspace, "shared", "guide_rdoc.md"))
    assert_includes index_entries(dir), ["notes.md", "File", "notes.md"]
    assert_includes index_entries(dir), ["shared/guide.rdoc", "File", "shared/guide_rdoc.md"]
  end
end
