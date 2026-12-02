module Adm
  class  PdfTestController < ::AuthenticatedController
    def report_sheet_reminder
      orchestra = Orchestra.find(params[:id])
      authorize orchestra, :show?
      pdf = ReportSheetReminderPdf.new(view_context, orchestra)
      from = BDZ_SETTINGS["contacts"]["gs"]

      pdf.create_content(from, orchestra.to_addressee, "Mitgliedermeldung #{@year}")

      date_prefix = Time.zone.now.strftime "%Y%m%d%H%M%S"

      send_data pdf.render, filename: "#{date_prefix}_meldebogen_erinnerung.pdf", type: "application/pdf",
                                disposition: "inline"
    end

    # Generates a single report sheet mailing letter (stamped with the yearly
    # template) for visual inspection. Nothing is persisted or sent.
    def report_sheet_mailing
      authorize :admin, :show?

      year = (params[:year].presence || (Time.zone.now.year + 1)).to_i
      orchestra = if params[:orchestra_id].present?
                    Orchestra.find(params[:orchestra_id])
      else
                    Orchestra.member_next_year.detect(&:report_sheet_required?) ||
                      Orchestra.this_year.detect(&:report_sheet_required?)
      end

      if orchestra.nil?
        redirect_back fallback_location: root_path, alert: "Kein Orchester für den Test gefunden"
        return
      end

      rsi = ReportSheetInput.new_for_orchestra(orchestra, year)
      file = ReportSheetMailingsJob.new.gen_anschreiben(orchestra, rsi)

      begin
        send_data File.binread(file.full_path), filename: file.orig_filename, type: "application/pdf",
                                                disposition: "inline"
      ensure
        FileUtils.rm_f(file.full_path) # test output must not linger in the archive
      end
    rescue StandardError => e
      Rails.logger.error("Test mailing PDF failed: #{e.message}")
      redirect_back fallback_location: root_path, alert: "PDF-Erzeugung fehlgeschlagen: #{e.message}"
    end
  end
end
