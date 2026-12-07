# frozen_string_literal: true

require "rails_helper"

RSpec.describe "admin/articles/_form", type: :view do
  let(:location_seule) { Produit.new(nom: "Robe loc", prixlocation: 60, prixvente: nil, caution: 210) }

  before do
    assign(:produit, location_seule)
  end

  it "coche la location et prépare la confirmation de prix sur une commande vente" do
    assign(:commande, Commande.new(type_locvente: "vente"))

    render partial: "admin/articles/form", locals: { article: Article.new }

    expect(rendered).to have_css('input[type="radio"][value="location"][checked]')
    expect(rendered).not_to have_css('input[type="radio"][value="vente"][checked]')
    expect(rendered).to have_css('form[data-controller="form-article"][data-action="submit->form-article#confirmMissingPrice"]')
    expect(rendered).to have_css('input[data-form-article-target="prixlocation_initial"][value="60.0"]', visible: :all)
    expect(rendered).to have_css('input[data-form-article-target="caution_initial"][value="210.0"]', visible: :all)
  end

  it "laisse la vente cochée sur une vente rapide" do
    commande = Commande.new(type_locvente: "vente")
    allow(commande).to receive(:a_completer?).and_return(true)
    assign(:commande, commande)

    render partial: "admin/articles/form", locals: { article: Article.new }

    expect(rendered).to have_css('input[type="radio"][value="vente"][checked]')
    expect(rendered).not_to have_css('input[type="radio"][value="location"][checked]')
  end

  it "exige un type sans en cocher un quand la commande est mixte et le produit a les deux prix" do
    assign(:produit, Produit.new(nom: "Les deux", prixlocation: 40, prixvente: 80))
    assign(:commande, Commande.new(type_locvente: "mixte"))

    render partial: "admin/articles/form", locals: { article: Article.new }

    expect(rendered).to have_css('input[type="radio"][value="location"][required]')
    expect(rendered).to have_css('input[type="radio"][value="vente"][required]')
    expect(rendered).not_to have_css('input[type="radio"][checked]')
  end
end
