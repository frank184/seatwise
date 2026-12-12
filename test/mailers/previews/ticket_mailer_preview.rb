class TicketMailerPreview < ActionMailer::Preview
  def confirmation
    event = Event.new(
      name: "Indie Folk Night",
      start_time: Time.zone.parse("2027-05-22 19:30")
    )
    customer = Customer.new(email: "preview@example.test")
    reservation = Reservation.new(event:, customer:, row_id: 2, seat_range: 4...7)

    TicketMailer.confirmation(reservation)
  end
end
