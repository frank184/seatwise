class CustomerMailerPreview < ActionMailer::Preview
  def sign_in_code
    customer = Customer.new(email: "preview@example.test")
    CustomerMailer.sign_in_code(customer, "123456")
  end
end
