FROM ruby:4.0.10-bookworm

RUN gem install ap2_mandate_verifier --version 1.7.0 --clear-sources --source https://rubygems.org --no-document

WORKDIR /quickstart
COPY examples/docker-quickstart/verify.rb examples/docker-quickstart/verify.rb
COPY test/support/multi_item_fixture.rb test/support/multi_item_fixture.rb
CMD ["ruby", "examples/docker-quickstart/verify.rb"]
