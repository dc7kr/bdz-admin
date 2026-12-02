require "fileutils"

class FileArchiveTool
  attr_accessor :settings, :timestamp

  def initialize(settings)
    self.settings = settings
    self.timestamp = Time.zone.now.strftime "%Y%m%d%H%M%S"
  end

  def archive_file(srcdir, filename, year)
    target = MailingFile.new(filename, filename, year)

    src_file_name = File.join(srcdir, filename)

    raise DocumentGenerationException("File does not exist: #{src_file_name}") unless File.exist? srcFileName

    Rails.logger.debug { "move #{srcFileName} to #{target.full_path}" }
    FileUtils.mv(srcFileName, target.full_path)

    target
  end

  # all parameters are MailingFile instances!
  def merge_pdfs(to_merge, out_file)
    pdftk_exe = settings.pdftk

    raise DocumentGenerationException, "pdftk binary does not exist: #{pdftk_exe}" unless File.exist?(pdftk_exe)

    FileUtils.mkdir_p(out_file.full_dir)

    # array form: no shell involved, no quoting problems, no chdir of the whole process
    args = to_merge.map(&:full_path) + [ "cat", "output", out_file.full_path ]
    Rails.logger.debug { "exec: #{pdftk_exe} #{args.join(' ')}" }

    return if system(pdftk_exe, *args)

    raise DocumentGenerationException, "pdftk merge failed (exit #{$?&.exitstatus})"
  end
end
