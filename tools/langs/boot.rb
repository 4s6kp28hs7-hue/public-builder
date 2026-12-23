# The start of every Ruby program in Idle Pro: runs the file, tells the app about errors, and feeds the debugger
module IdleBoot
  BOOT = "/.idle/boot.rb"
  OUT = File.open("/.idle/ch", "w")
  IN = File.open("/.idle/ch", "r")
  OUT.sync = true
  @depth = 0

  def self.json(v)
    case v
    when String
      s = v.dup.force_encoding("UTF-8").scrub("?")
      '"' + s.gsub(/[\u0000-\u001f"\\]/) { |c| format("\\u%04x", c.ord) } + '"'
    when Array then "[" + v.map { |x| json(x) }.join(",") + "]"
    when Hash then "{" + v.map { |k, x| json(k.to_s) + ":" + json(x) }.join(",") + "}"
    when nil then "null"
    else v.to_s
    end
  end

  def self.send(kind, v) = OUT.write(kind + json(v) + "\n")
  def self.clean(f) = f.to_s.sub(/\A(\.?\/)+/, "")

  def self.show(v)
    s = v.inspect
    s = s.dup.force_encoding("UTF-8").scrub("?")
    s.length > 600 ? s[0, 600] + "…" : s
  rescue Exception => e
    "(inspect failed: #{e.class})"
  end

  def self.user?(path) = !path.nil? && !path.start_with?("/.idle", "/bundle", "/usr/", "<internal", "(eval", "eval")

  # the constants of the program (not its classes); looked up again only when there are new ones
  def self.constants
    all = Object.constants
    return @mine if @seen == all.length
    @seen = all.length
    @mine = (all - CONSTANTS).select do |n|
      !Object.autoload?(n) && user?(Object.const_source_location(n)&.first) && !Object.const_get(n).is_a?(Module)
    end
  end

  def self.snapshot(b, path, line)
    names = b.local_variables
    locals = names.map { |n| v = b.local_variable_get(n); [n.to_s, v.class.to_s, show(v)] }
    me = b.receiver
    top = me.equal?(TOPLEVEL_BINDING.receiver)
    unless top
      locals.unshift(["self", me.class.to_s, show(me)])
      me.instance_variables.each { |n| v = me.instance_variable_get(n); locals << [n.to_s, v.class.to_s, show(v)] }
    end
    globals = (global_variables - GLOBALS).map { |n| v = eval(n.to_s, TOPLEVEL_BINDING); [n.to_s, v.class.to_s, show(v)] }
    globals += TOPLEVEL_BINDING.receiver.instance_variables.map { |n| v = TOPLEVEL_BINDING.receiver.instance_variable_get(n); [n.to_s, v.class.to_s, show(v)] }
    constants.each { |n| v = Object.const_get(n); globals << [n.to_s, v.class.to_s, show(v)] }
    frames = caller_locations(0).select { |l| user?(l.path) && l.lineno > 0 }
    stack = frames.first(100).map do |l|
      name = l.label.to_s.sub("<compiled>", "<main>")
      [name, l.lineno, clean(l.path)]
    end
    stack[0][1] = line if stack[0]
    { file: clean(path), line: line, func: stack[0] ? stack[0][0] : "main", depth: frames.length, raw: @raw,
      locals: locals, globals: globals, stack: stack }
  end

  # Full speed: Ruby itself stops at the lines of the breakpoints, the others aren't traced at all. Possible for the
  # main file (its code is at hand); with breakpoints in other files every line is still looked at.
  def self.aim(part)
    files = part.drop(1).each_slice(2).to_a
    return unless files.all? { |f, _| f == @main }
    @aimed = files.flat_map { |_, l| l.split(",").map(&:to_i) }.filter_map do |n|
      t = TracePoint.new(:line) { |e| @tp.disable; stopped(e.binding, e.path, e.lineno, caller_locations(0).length) }
      begin
        t.enable(target: @iseq, target_line: n)
        t
      rescue ArgumentError
        nil                  # nothing to run on that line
      end
    end
  end

  def self.stopped(b, path, line, raw)
    @fast = nil
    @aimed&.each(&:disable)
    @aimed = nil
    @tp.disable
    @raw = raw
    begin
      pause(b, path, line) if b
    ensure
      @tp.enable unless @aimed
    end
  end

  def self.pause(b, path, line)
    send("L", snapshot(b, path, line))
    while (r = IN.gets)
      r = r.chomp.force_encoding("UTF-8")
      return if r == "go"
      if r.start_with?("fast:")
        part = r.split("\t").drop(1)
        lines = {}
        part.drop(1).each_slice(2) { |f, l| l.split(",").each { |n| (lines[n.to_i] ||= {})[f] = true } }
        @fast = [part[0].to_i, lines]
        aim(part) if @fast[0] < 0
        return
      end
      if r == "stop"
        $stdout.flush
        exit!(0)
      end
      next unless r.start_with?("eval:")
      begin
        v = b.eval(r[5..], "(eval)", 1)
        send("V", [show(v), false, snapshot(b, path, line)])
      rescue Exception => e
        send("V", ["#{e.class}: #{e.message.lines.first.to_s.chomp.sub(/\A\(eval\):1: /, "")}", true, nil])
      end
    end
  end

  # the message of ruby: file:line:in 'method': text (Class), then the other lines of the program
  def self.report(e)
    $stdout.flush
    if e.is_a?(SyntaxError)
      text = e.message.to_s.gsub(/\e\[[\d;]*m/, "")
      $stderr.puts text
      m = text.match(/^([^:\n]+):(\d+): *(.*)$/)
      detail = text[/\^~*\s+(.+)$/, 1] || (m && m[3]) || "syntax error"
      send("E", [clean(m[1]), m[2].to_i, "syntax error: " + detail.strip]) if m
    else
      at = (e.backtrace || []).reject { |l| l.start_with?("/.idle", "<internal", "eval:") || l !~ /\A.+?:\d+/ }
      at = at.map { |l| l.sub("'<compiled>'", "'<main>'") }
      first = at[0] || "ruby"
      msg = e.message.to_s
      $stderr.puts "#{first}: #{msg.empty? ? e.class.to_s : msg} (#{e.class})"
      at.drop(1).first(30).each { |l| $stderr.puts "\tfrom #{l}" }
      mine = at.find { |l| user?(l) && l =~ /\A(.+?):(\d+)/ }
      if mine && mine =~ /\A(.+?):(\d+)/
        send("E", [clean($1), $2.to_i, "#{e.class}: #{msg.lines.first.to_s.chomp}"])
      end
    end
    $stderr.flush
  end

  def self.finish(code)
    begin
      at = $stdout
      at.flush
    rescue StandardError
    end
    exit!(code)
  end

  def self.run(file)
    $0 = file
    path = file
    tp = nil
    if ENV["IDLE_DEBUG"] == "1"
      tp = TracePoint.new(:line) do |t|
        # a long loop is running: only the breakpoints (or a return to the function being stepped) are told
        if (f = @fast)
          next unless (f[1][t.lineno] && f[1][t.lineno][clean(t.path)]) || (f[0] >= 0 && !caller_locations(f[0], 1)&.first)
        end
        stopped(t.binding, t.path, t.lineno, caller_locations(0).length) if user?(t.path)
      end
    end
    code = 0
    begin
      src = File.read(path, encoding: "UTF-8")
      @main = clean(path)
      @tp = tp
      @iseq = iseq = RubyVM::InstructionSequence.compile(src, path, File.expand_path(path))
      tp&.enable
      iseq.eval
    rescue SystemExit => e
      code = e.status
    rescue Exception => e
      tp&.disable
      @aimed&.each(&:disable)
      report(e)
      code = 1
    ensure
      tp&.disable
    end
    code
  end

  def self.repl
    require "ripper"
    b = TOPLEVEL_BINDING
    buf = +""
    n = 1
    loop do
      print "irb(main):#{format("%03d", n)}#{buf.empty? ? ">" : "*"} "
      line = $stdin.gets
      break if line.nil? || (buf.empty? && ["exit", "quit"].include?(line.strip))
      n += 1
      buf << line
      # an open block or string: more lines
      begin
        RubyVM::InstructionSequence.compile(buf)
      rescue SyntaxError => e
        next if !line.strip.empty? && e.message =~ /unexpected end-of-input|unterminated|expected (a|an) .*(end|to close)|unexpected end of/
      end
      begin
        v = b.eval(buf, "(irb)", n - buf.lines.size)
        b.local_variable_set(:_, v)
        puts "=> #{show(v)}"
      rescue SystemExit
        break
      rescue Exception => e
        puts "#{e.message.lines.first.to_s.chomp} (#{e.class})"
      end
      buf = +""
    end
    0
  end
end

$stdout.sync = true
$stderr.sync = true
$LOAD_PATH.unshift("/") unless $LOAD_PATH.include?("/")
require "json"
ARGV.replace(JSON.parse(ENV["IDLE_ARGS"] || "[]"))
IdleBoot.const_set(:GLOBALS, global_variables + [:$_, :$~])
IdleBoot.const_set(:CONSTANTS, Object.constants)
idle_file = ENV["IDLE_FILE"].to_s
ENV.delete("IDLE_ARGS"); ENV.delete("IDLE_FILE")
at_exit { }
IdleBoot.finish(idle_file.empty? ? IdleBoot.repl : IdleBoot.run(idle_file))
