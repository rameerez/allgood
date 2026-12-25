# frozen_string_literal: true

module Allgood
  # Optional inputs to ordinary checks. Never expose a filesystem path or
  # command diagnostic in a public health response.
  module HostCapacity
    def self.disk_percent(path = "/")
      path = path.respond_to?(:to_path) ? path.to_path : path.to_s
      path = "./#{path}" if path.start_with?("-")
      rows = sample("df", "-P", path)
      if rows.size == 2 && rows.first.start_with?("Filesystem")
        # Both the device and mount point can contain spaces. POSIX df can
        # report negative availability and usage over 100% on a full disk.
        percentages = rows.last.scan(/\s\d+\s+\d+\s+-?\d+\s+(\d+)%(?=\s+\S)/)
        return Integer(percentages.first.first, 10) if percentages.one?
      end
      raise Error, "Disk usage unavailable"
    end

    def self.memory_percent
      rows = sample("free").grep(/\A\s*Mem:\s/)
      if rows.one? && (match = rows.first.match(/\A\s*Mem:\s+(\d+)\s+(\d+)(?:\s+\d+)+\s*\z/))
        total, used = Integer(match[1], 10), Integer(match[2], 10)
        return used * 100 / total if total.positive? && used <= total
      end
      raise Error, "Memory usage unavailable"
    end

    def self.sample(*argv)
      IO.pipe do |reader, writer|
        pid = Process.spawn({ "LC_ALL" => "C" }, *argv, in: File::NULL, out: writer, err: File::NULL)
        writer.close
        rows = reader.binmode.readlines
        _, status = Process.wait2(pid)
        status.success? ? rows : []
      ensure
        # A check timeout must also interrupt a stuck filesystem probe.
        # Only signal our own child while it is still running.
        if pid && !status && !Process.waitpid(pid, Process::WNOHANG)
          Process.kill("KILL", pid)
          Process.detach(pid)
        end
      end
    rescue SystemCallError, IOError, ArgumentError
      []
    end
    private_class_method :sample
  end
end
