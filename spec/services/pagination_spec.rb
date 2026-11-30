require "rails_helper"

RSpec.describe Pagination do
  describe "offset handling" do
    it "resets an offset that does not start on a page boundary" do
      pagination = described_class.new(offset: 3, per_page: 5, total_count: 12)

      expect(pagination.offset).to eq(0)
      expect(pagination.current_page).to eq(1)
    end

    it "exposes navigation state for a valid page" do
      pagination = described_class.new(offset: 5, per_page: 5, total_count: 12)

      expect(pagination.previous_page?).to be(true)
      expect(pagination.previous_offset).to eq(0)
      expect(pagination.next_page?).to be(true)
      expect(pagination.next_offset).to eq(10)
      expect(pagination.current_page).to eq(2)
    end

    it "does not expose a next page at the end of the collection" do
      pagination = described_class.new(offset: 10, per_page: 5, total_count: 12)

      expect(pagination.next_page?).to be(false)
      expect(pagination.visible?).to be(true)
    end
  end

  describe "apply" do
    it "paginates Active Record relations" do
      pagination = described_class.new(offset: 5, per_page: 5, total_count: 12)
      relation = double("relation")

      expect(relation).to receive(:limit).with(5).and_return(relation)
      expect(relation).to receive(:offset).with(5).and_return(:page)

      expect(pagination.apply(relation)).to eq(:page)
    end

    it "paginates arrays without requiring database queries" do
      pagination = described_class.new(offset: 2, per_page: 2, total_count: 5)

      expect(pagination.apply(%w[a b c d e])).to eq(%w[c d])
    end
  end
end
