# frozen_string_literal: true

require_relative "../test_helper"
require "tmpdir"

class HostCapacityTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TEST_ROUTER
  end

  def setup
    @previous_path = ENV["PATH"]
    @commands = Dir.mktmpdir("allgood-capacity")
    ENV["PATH"] = @commands
    Allgood.instance_variable_set(:@configuration, nil)
    Allgood::CacheStore.instance.send(:initialize)
  end

  def teardown
    ENV["PATH"] = @previous_path
    FileUtils.remove_entry(@commands)
    Allgood.instance_variable_set(:@configuration, nil)
  end

  def test_disk_uses_the_requested_path_as_one_operand
    command "df", <<~SH
      test "$LC_ALL" = C
      test "$#" = 2
      test "$1" = -P
      test "$2" = './-data ; echo unexpected'
      echo 'Filesystem 512-blocks Used Available Capacity Mounted on'
      echo '/dev/Volume 2  100 89 11 89% /Volumes/Flight Data'
    SH
    operand = "-data ; echo unexpected"
    assert_equal 89, Allgood::HostCapacity.disk_percent(operand)
    assert_equal 89, Allgood::HostCapacity.disk_percent(Struct.new(:to_path).new(operand))
  end

  def test_disk_can_exceed_100_percent_when_reserved_blocks_are_in_use
    disk "101 -1 101%"
    assert_equal 101, Allgood::HostCapacity.disk_percent
  end

  def test_memory_rounds_down_and_ignores_swap
    memory "1000 899 101 0 0 101"
    assert_equal 89, Allgood::HostCapacity.memory_percent
  end

  def test_a_real_zero_is_valid
    disk "0 100 0%"
    memory "100 0 100"
    assert_equal 0, Allgood::HostCapacity.disk_percent
    assert_equal 0, Allgood::HostCapacity.memory_percent
    assert_raises(Allgood::Error) { Allgood::HostCapacity.disk_percent("/private\0path") }
  end

  def test_empty_missing_and_failed_commands_do_not_read_as_zero
    assert_unavailable
    command "df", "exit 0"
    command "free", "exit 0"
    assert_unavailable
    disk "10 90 10%", status: 1
    memory "100 10 90", status: 2
    assert_unavailable
  end

  def test_malformed_samples_never_pass
    ["0 100 0", "x 100 0%", "0 100 0.1%", "0 100 -5%"].each do |row|
      disk row
      assert_raises(Allgood::Error) { Allgood::HostCapacity.disk_percent }
    end
    ["0 0 0", "100 -8 108", "100 101 0", "100 8.5 91", "100 8MB 92", "100"].each do |row|
      memory row
      assert_raises(Allgood::Error) { Allgood::HostCapacity.memory_percent }
    end
  end

  def test_controller_returns_503_at_the_boundary_and_hides_failed_command_output
    Allgood.configuration.check("Disk") { expect(Allgood::HostCapacity.disk_percent).to_be_less_than(90) }
    Allgood.configuration.check("Memory") { expect(Allgood::HostCapacity.memory_percent).to_be_less_than(90) }
    header "Accept", "application/json"

    disk "89 11 89%"
    memory "100 89 11"
    get "/"
    assert_equal 200, last_response.status

    disk "90 10 90%"
    get "/"
    assert_equal 503, last_response.status

    disk "89 11 89%"
    memory "100 90 10"
    get "/"
    assert_equal 503, last_response.status

    command "df", "echo 'private-path'; exit 1"
    command "free", "echo 'private-detail'"
    get "/"
    assert_equal 503, last_response.status
    refute_includes last_response.body, "private"
    assert_includes last_response.body, "Disk usage unavailable"
    assert_includes last_response.body, "Memory usage unavailable"
  end

  def test_check_timeout_interrupts_a_stuck_command
    command "df", "exec /bin/sleep 5"
    Allgood.configuration.check("Disk", timeout: 0.1) do
      expect(Allgood::HostCapacity.disk_percent).to_be_less_than(90)
    end
    Timeout.timeout(2) { get "/" }
    assert_equal 503, last_response.status
    assert_includes last_response.body, "Check timed out after 0.1 seconds"
  end

  private

  def command(name, body)
    path = File.join(@commands, name)
    File.write(path, "#!/bin/sh\nset -eu\n#{body}\n")
    File.chmod(0o700, path)
  end

  def disk(row, status: 0)
    command "df", <<~SH
      test "$2" = /
      echo 'Filesystem 1024-blocks Used Available Capacity Mounted on'
      echo 'device 100 #{row} /'
      exit #{status}
    SH
  end

  def memory(row, status: 0)
    command "free", <<~SH
      test "$LC_ALL" = C
      echo '        total used free'
      echo 'Mem:    #{row}'
      echo 'Swap:   1000 0 1000'
      exit #{status}
    SH
  end

  def assert_unavailable
    assert_raises(Allgood::Error) { Allgood::HostCapacity.disk_percent }
    assert_raises(Allgood::Error) { Allgood::HostCapacity.memory_percent }
  end
end
