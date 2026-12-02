class ReportSheetMailingsController < AuthenticatedNonResourceController
  include BulkMailHelper

  def gen_mailings
    authorize :admin, :show?

    now = Time.zone.now

    rs_year = if params[:year].nil?
                now.year + 1
    else
                params[:year].to_i
    end

    ReportSheetMailingsJob.perform_later(rs_year, @current_user)

    respond_to do |format|
      format.html do
        redirect_to home_cron_path, notice: t("report_sheet_mailing.generation_triggered")
      end
    end
  end
end
