#!/usr/bin/env ruby

require "tmpdir"
require_relative "../lib/camcontest"

ha = Trompie::HA.new

force = ARGV.include?("--force")


if ha.make_req(:states, "input_boolean.camcontest").false? and not force
  puts "input_boolean.camcontest is false; we abort here"  
  exit 0
end

if ha.make_req(:states, "binary_sensor.people_home").true? and not force
  puts "people are reported home, we abort here"
  exit 0
end

FileUtils.mkdir_p(TMPDIR)
File.open(File.join(TMPDIR, "capture.lock"), "a") do |lock|
  abort "could not lock camera capture" unless lock.flock(File::LOCK_EX)

  Dir.mktmpdir("capture-", TMPDIR) do |capture_dir|
    files = 1.upto(STEPS).map do |step|
      file = File.join(capture_dir, "file-#{"%02i" % step}-#{Time.now.strftime("%Y%d%m-%H%M%S")}.jpg")
      image = ha.make_req(:camera_proxy, "camera.livingroom_sw", raw: true)
      File.binwrite(file, image)
      sleep INTERVAL if STEPS != step
      file
    end

    stdout_str, status = llm_describe_images(prompt, files: files)
    abort "llm failed (#{status})" unless status.success?

    level = stdout_str[/Level\s+(\d+)/, 1].to_i

    if level >= 6 || force
      report_dir = "/home/mit/camcontest/report-#{Time.now.strftime('%Y%m%d%H%M')}-#{"%03d" % level}"
      begin
        Dir.mkdir(report_dir)
      rescue Errno::EEXIST
        report_dir = Dir.mktmpdir("#{File.basename(report_dir)}-", File.dirname(report_dir))
      end

      FileUtils.cp(files, report_dir)
      report_files = files.map { |file| File.join(report_dir, File.basename(file)) }
      rep = Report.new(report_files, prompt, stdout_str.strip)
      rep.save

      if level >= 7 || force
        text = stdout_str.strip.sub(/\ALevel\s+\d+\s*\|\s*/i, "")
        mqttcon = Trompie::MMQTT.new
        mqttcon.submit("camcontest/level", level.to_s, retain: false, qos: 0)
        mqttcon.submit("camcontest/text", text, retain: false, qos: 0)
        mqttcon.submit("camcontest/image", File.binread(rep.output_file), retain: false, qos: 0)
      end
      puts rep.output_file
    else
      warn "no report generated"
    end

    puts stdout_str
  end
end
