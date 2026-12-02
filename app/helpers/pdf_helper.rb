module PdfHelper
  # single implementation lives in the mailing job; returns a MailingFile
  def gen_anschreiben(orchestra, rsi)
    ReportSheetMailingsJob.new.gen_anschreiben(orchestra, rsi)
  end
end
