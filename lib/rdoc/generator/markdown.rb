# frozen_string_literal: true

require "erb"
require "nokogiri"
require "csv"

# Generates Markdown output and a CSV search index from an RDoc store.
class RDoc::Generator::Markdown
  RDoc::RDoc.add_generator self

  require_relative "markdown/syntax"
  require_relative "markdown/references"
  require_relative "markdown/html_input"
  require_relative "markdown/descriptions"
  require_relative "markdown/formatter"
  require_relative "markdown/index"
  require_relative "markdown/paths"
  require_relative "markdown/selection"
  require_relative "markdown/signatures"

  include Descriptions
  include Index
  include Paths

  # Directory containing ERB templates.
  TEMPLATE_DIR = File.expand_path(File.join(File.dirname(__FILE__), "..", "..", "templates"))

  # Prepared objects and lookup tables used during one generation run.
  GenerationState = Data.define(
    :classes,
    :pages,
    :class_output_paths,
    :markdown_output_object_ids,
    :known_output_paths,
    :root_path_segment
  )

  # Source store for generated content.
  #
  # @return [RDoc::Store]
  attr_reader :store

  # Creates a generator for an RDoc store and options.
  #
  # @param store [RDoc::Store] Source documentation store.
  # @param rdoc_options [RDoc::Options] Generator options.
  def initialize(store, rdoc_options)
    @store = store
    @options = rdoc_options
    @source_dir = File.expand_path(rdoc_options.root.to_s)
  end

  # Writes class files, page files, and the search index.
  #
  # @return [void]
  def generate
    debug("Setting things up ")
    setup

    debug("Generate documentation in #{output_dir}")
    emit_classfiles

    debug("Generate pages in #{output_dir}")
    emit_pagefiles

    debug("Generate index file in #{output_dir}")
    emit_csv_index
  end

  # Strips leading YAML frontmatter from raw Markdown pages.
  #
  # @param content [String] Raw Markdown content.
  # @return [String] Markdown without leading YAML frontmatter.
  def self.strip_yaml_frontmatter(content)
    first_line, *remaining = content.lines
    return content unless first_line&.rstrip == "---"

    closing_index = remaining.index { |line| line.rstrip == "---" }
    return content unless closing_index && yaml_frontmatter?(remaining.first(closing_index))

    remaining.drop(closing_index + 1).drop_while { |line| line.match?(/\A\s+\z/) }.join
  end

  # Reports whether lines form a valid YAML frontmatter block.
  #
  # @param lines [Array<String>] Lines between frontmatter delimiters.
  # @return [Boolean]
  def self.yaml_frontmatter?(lines)
    lines.first&.match?(/\A[^\s:]+:/) && lines.all? { |line| line.match?(/\A(?:[^\s:]+:|\s)/) }
  end
  private_class_method :yaml_frontmatter?

  private

  attr_reader :generation_state, :options, :source_dir, :output_dir

  # Classes and modules selected for output.
  #
  # @return [Array<RDoc::Context>]
  def classes
    generation_state.classes
  end

  # Text files selected for output.
  #
  # @return [Array<RDoc::TopLevel>]
  def pages
    generation_state.pages
  end

  # Applies final whitespace and link normalization before writing Markdown.
  # Blank-line cleanup skips code: a fence is longer than any backtick run it contains.
  #
  # @param content [String] Markdown content.
  # @param current_output_path [String] Output path for the file being written.
  #
  # @return [String] Final Markdown ending with one newline.
  def finalize_markdown(content, current_output_path:)
    normalized = Paths.rewrite_internal_links(
      content.lines.map(&:rstrip).join("\n"),
      current_output_path, generation_state
    ).gsub(/(`{3,}).+?\1|\n{3,}/m) { ($1) ? $& : "\n\n" }
      .gsub(/(`{3,}).+?\1|^(#+ [^\n]+)\n\n/m) { ($2) ? "#{$2}\n" : $& }
    "#{normalized}\n"
  end

  # Prints a message when RDoc debug output is enabled.
  #
  # @param str [String] Message to print.
  #
  # @return [void]
  def debug(str)
    # RDoc exposes --debug through this global and does not mirror it on options.
    # standard:disable Style/GlobalVars
    return unless $DEBUG_RDOC
    # standard:enable Style/GlobalVars

    puts "[rdoc-markdown] #{str}"
  end

  # Writes one Markdown file per selected class or module.
  #
  # @return [void]
  def emit_classfiles
    template_content = File.read(File.join(TEMPLATE_DIR, "classfile.md.erb"))
    template = ERB.new(template_content, trim_mode: "-")

    classes.each do |klass|
      content = template.result(binding)
      output_path = output_path_for(klass)
      out_file = Pathname.new("#{output_dir}/#{output_path}")
      out_file.dirname.mkpath
      File.write(out_file, finalize_markdown(content, current_output_path: output_path))
    end
  end

  # Writes one Markdown file per selected text page.
  #
  # @return [void]
  def emit_pagefiles
    pages.each do |page|
      output_path = page_output_path(page)
      out_file = Pathname.new("#{output_dir}/#{output_path}")
      out_file.dirname.mkpath

      if page.relative_name.match?(/\.(?:md|markdown)\z/i)
        next File.binwrite(out_file, self.class.strip_yaml_frontmatter(File.binread(File.expand_path(page.absolute_name, source_dir))))
      end

      content = describe(page)
      File.write(out_file, finalize_markdown(content, current_output_path: output_path))
    end
  end

  # Prepares sorted objects and link lookup state for generation.
  #
  # @return [void]
  def setup
    classes = Selection.classes(store)
    class_output_paths = classes.to_h { |klass| [klass.full_name, output_path_for(klass)] }
    pages = Selection.pages(store)
    known_output_paths = Set.new
    (class_output_paths.values + pages.map { |page| page_output_path(page) }).each do |path|
      warn "rdoc-markdown: several inputs write #{path}; only the last one is kept" unless known_output_paths.add?(path)
    end

    @output_dir = options.op_dir
    @generation_state = GenerationState.new(
      classes: classes,
      pages: pages,
      class_output_paths: class_output_paths,
      markdown_output_object_ids: (classes + pages).to_set(&:object_id),
      known_output_paths: known_output_paths,
      root_path_segment: Pathname.new(options.root || ".").basename
    )
  end
end
