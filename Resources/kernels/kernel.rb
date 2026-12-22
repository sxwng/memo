# Memo's Ruby session: runs code blocks one after another at the top level. See PROTOCOL.md.
require "ripper"

module MemoSession
  TOKEN = ENV.delete("MEMO_TOKEN")
  FOLDER = ENV.delete("MEMO_DIR")
  RS = "\x1e"
  # Values nobody asked to see: of definitions, assignments and loops.
  QUIET = %i[assign opassign massign def defs class sclass module while until while_mod until_mod for alias undef void_stmt BEGIN END].freeze
  LOOPS = /\A(each\w*|reverse_each|times|upto|downto|step|loop)\z/.freeze
  @count = 0

  class << self
    def frame(kind, argument = "")
      STDOUT.write("#{RS}#{TOKEN}\t#{kind}\t#{argument}#{RS}")
      STDOUT.flush
    end

    def send_text(kind, text)
      path = File.join(FOLDER, "rb#{@count += 1}")
      File.binwrite(path, text.to_s)
      frame(kind, path)
    end

    def shows?(code)
      return false if code.rstrip.end_with?(";")
      last = Ripper.sexp(code)&.dig(1)&.last or return false
      return false if QUIET.include?(last[0])
      return true unless last[0] == :method_add_block
      name = last[1].flatten.select { |part| part.is_a?(String) }.reject { |part| part == "." }
      call = last[1]
      call = call[1] if %i[method_add_arg].include?(call[0])
      method = call[0] == :call || call[0] == :command_call ? call[3] : call[1]
      word = method.is_a?(Array) && method[1].is_a?(String) ? method[1] : name.last.to_s
      !word.match?(LOOPS)
    end

    def explain(error, name)
      own = ->(text) { text.to_s.gsub("#{name}:", "line ").gsub(name, "Block") }
      return "SyntaxError: " + own.(error.message) if error.is_a?(SyntaxError)
      text = "#{error.class}: #{own.(error.message)}"
      text += "\nTo install it, run this in a terminal block: gem install #{error.path}" if error.is_a?(LoadError) && error.path && !error.path.start_with?("/", ".")
      where = (error.backtrace || []).reject { |line| line.start_with?(__FILE__) || line.include?("<internal:") || line.include?("kernel_require.rb") }
      where = where.map { |line| own.(line.sub(/:in [`']eval'\z/, "").sub(/:in [`']<(main|top \(required\))>'\z/, "")) }
      ([text] + where.first(12).map { |line| "    #{line}" }).join("\n")
    end

    def run(code, name)
      $PROGRAM_NAME = name
      value = eval(code, TOPLEVEL_BINDING, name, 1)
      send_text("result", value.inspect) if !value.nil? && shows?(code)
      true
    rescue Interrupt
      send_text("error", "Stopped.")
      false
    rescue SystemExit => leave
      send_text("error", "exit(#{leave.status})") unless leave.success?
      leave.success?
    rescue Exception => error # rubocop:disable Lint/RescueException
      send_text("error", explain(error, name))
      false
    end

    def ask
      STDOUT.flush
      send_text("input", "")
      STDIN.gets
    end

    def start
      [STDOUT, STDERR].each { |stream| stream.sync = true }
      Encoding.default_external = Encoding::UTF_8
      begin
        Process.setpgid(0, 0) # so Stop also reaches programs a block started
      rescue SystemCallError
        nil
      end
      blocks = 0
      while (line = next_line)
        opening = "#{RS}#{TOKEN}\trun\t"
        next unless line.start_with?(opening)
        # In the note's folder, so require_relative finds the files beside the note.
        name = File.join(Dir.pwd, "Block #{blocks += 1}")
        good = run(File.read(line.chomp[opening.length..-1], encoding: "UTF-8"), name)
        finish(good)
      end
    end

    def next_line
      STDIN.gets
    rescue Interrupt
      retry
    end

    def finish(good)
      STDOUT.flush
      STDERR.write("#{RS}#{TOKEN}\tdone\t#{RS}")
      frame("done", good ? "ok" : "error")
    rescue Interrupt
      retry
    end
  end
end

module Kernel
  # Private, as Ruby's own is: Ripper reads from anything that has a public one.
  private def gets(*)
    $_ = MemoSession.ask
  end
end

MemoSession.start
