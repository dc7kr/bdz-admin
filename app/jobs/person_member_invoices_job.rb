class PersonMemberInvoicesJob < BaseInvoicesJob
  # never retry: a retry would mail invoices again. Overlapping runs are prevented by with_db_lock
  # (the sidekiq-unique-jobs lock options used before had no effect, that gem is not installed).
  sidekiq_options retry: false

  # Runs from sidekiq-cron on Jan 1 (and monthly for members who joined later) and from the admin UI.
  # Safe to run again: members with a fee booking for the year are skipped (PersonMember.notinvoiced).
  def perform(year = nil, user_id = nil)
    year = (year || Time.zone.now.year).to_i

    ran = with_db_lock("person_member_invoices") { run(year, user_id) }
    logger.warn("PersonMemberInvoicesJob #{year} skipped: another run is in progress") unless ran
  end

  def run(year, user_id)
    init_fields(user_id)
    letters = []

    person_members = PersonMember.notinvoiced(year).includes(:tariff, :member).to_a

    if person_members.empty?
      logger.info("No pending invoices. PersonMemberInvoiceJob done.")
      return
    end

    logger.info("PersonMemberInvoicesJob #{year}: #{person_members.size} members to invoice")

    mailing_tool = MailingTool.new(year, "gs", "RECHNUNG#{year}", "Beitragsrechnung #{year}")

    failures = []
    counts = Hash.new(0)

    person_members.each do |pm|
      mglnr = pm.member.mglnr

      begin
        I18n.with_locale(:de) do
          logger.debug("Gen invoice for: #{mglnr}")
          invoice_file = person_member_invoice(pm, year, failures)

          if invoice_file.nil?
            counts[:skipped] += 1
            next
          end

          logger.debug("PDF File archived as #{invoice_file}")

          add_mailer_params = { year: year, mglnr: mglnr }

          result = mailing_tool.deliver_mailing(InvoiceMail, pm.to_addressee, invoice_file, nil, letters,
                                                add_mailer_params)
          counts[result[:mode] == "L" ? :letter : :mail] += 1
          failures << "#{mglnr}: E-Mail versendet, aber vom Mailserver nicht bestätigt" if result[:unconfirmed]
        end
      rescue StandardError => e
        counts[:error] += 1
        logger.error("Invoice processing failed for #{mglnr}: #{e.class}: #{e.message}")
        logger.error(e.backtrace.first(10).join("\n"))
        failures << "#{mglnr}: #{e.class}: #{e.message}"
      end
    end

    logger.info("PersonMemberInvoicesJob #{year} done: #{counts.inspect}")

    pdf_merged_file = nil

    if letters.size.positive?

      pdf_filename = "#{date_prefix}-em-beitragsrechnungen.pdf"

      pdf_merged_file = MailingFile.new(pdf_filename, pdf_filename, year.to_s)
      archive_tool.merge_pdfs(letters, pdf_merged_file)
    end

    ddFile = sepa_writer.generate_file

    notify_admins_safely(ddFile, pdf_merged_file, generator_session_id, failures: failures)
  end

  # Creates invoice, PDF and bookings for one member. Returns the PDF file, or nil (with a reason
  # appended to failures) if nothing was invoiced.
  def person_member_invoice(person, year, failures)
    mglnr = person.member.mglnr
    invoice = person.gen_invoice(year)

    if invoice.nil?
      failures << "#{mglnr}: keine Rechnung erzeugt (Tarif #{person.tariff.description})"
      return nil
    end

    # an invoice without a fee booking means an earlier run broke half-way: do not create a second
    # one with the same number, let an admin look at it
    # (Invoice#number reads number_suffix; gen_invoice stores "<mglnr>-BEITRAG<year>" in the legacy field)
    legacy_number = invoice.attributes["number"]
    if legacy_number.present? && CorikaInvoices::Invoice.where(number: legacy_number).exists?
      failures << "#{mglnr}: Rechnung #{legacy_number} existiert bereits, aber ohne Beitragsbuchung - bitte prüfen"
      return nil
    end

    invoice.generator_session_id = generator_session_id
    invoice.save!

    invoice_file = begin
      invoice.gen_pdf
    rescue StandardError
      invoice.destroy
      raise
    end

    if invoice_file.nil?
      logger.error("Could not generate invoice: #{mglnr}")
      invoice.destroy # otherwise the next run would find it and skip this member
      failures << "#{mglnr}: PDF konnte nicht erzeugt werden"
      return nil
    end

    booking_txt = "Beitrag #{person.tariff.description} #{year}"

    # both bookings or none: the fee booking marks the member as invoiced
    # (the fee booking comes first, so the member is only added to the SEPA file once it is booked)
    ActiveRecord::Base.transaction do
      booking = person.member.create_invoice_booking(year, invoice, invoice_file.orig_filename, booking_txt)
      raise "fee booking not saved: #{booking.errors.full_messages.join(', ')}" unless booking.persisted?

      dd_booking = person.member.create_dd_booking(sepa_writer, invoice, year)
      raise "direct debit booking not saved: #{dd_booking.errors.full_messages.join(', ')}" if dd_booking && !dd_booking.persisted?
    end

    invoice_file
  end
end
