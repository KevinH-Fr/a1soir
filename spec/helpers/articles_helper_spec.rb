# frozen_string_literal: true

require "rails_helper"

RSpec.describe ArticlesHelper, type: :helper do
  describe "#article_form_locvente" do
    let(:commande_vente) { Commande.new(type_locvente: "vente") }
    let(:commande_mixte) { Commande.new(type_locvente: "mixte") }
    let(:location_seule) { Produit.new(prixlocation: 50, prixvente: nil) }
    let(:vente_seule) { Produit.new(prixvente: 90, prixlocation: 0) }
    let(:les_deux) { Produit.new(prixlocation: 50, prixvente: 90) }

    it "impose la location quand le produit n'a qu'un prix de location" do
      expect(helper.article_form_locvente(Article.new, location_seule, commande_vente)).to eq("location")
    end

    it "impose la vente sur une commande mixte quand le produit n'a qu'un prix de vente" do
      expect(helper.article_form_locvente(Article.new, vente_seule, commande_mixte)).to eq("vente")
    end

    it "suit la commande quand le produit a les deux prix" do
      expect(helper.article_form_locvente(Article.new, les_deux, commande_vente)).to eq("vente")
      expect(helper.article_form_locvente(Article.new, les_deux, commande_mixte)).to be_nil
    end

    it "laisse la vente rapide en vente même pour un produit de location" do
      allow(commande_vente).to receive(:a_completer?).and_return(true)

      expect(helper.article_form_locvente(Article.new, location_seule, commande_vente)).to eq("vente")
    end

    it "conserve le type d'un article déjà enregistré" do
      article = Article.new(locvente: "location")
      allow(article).to receive(:persisted?).and_return(true)

      expect(helper.article_form_locvente(article, vente_seule, commande_vente)).to eq("location")
    end

    it "conserve un type déjà saisi sur un article neuf" do
      article = Article.new(locvente: "vente")

      expect(helper.article_form_locvente(article, location_seule, commande_vente)).to eq("vente")
    end
  end
end
