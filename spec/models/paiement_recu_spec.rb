# frozen_string_literal: true

require "rails_helper"

RSpec.describe PaiementRecu, type: :model do
  let(:client) do
    Client.create!(
      nom: "Paiement",
      prenom: "Moyen",
      propart: "particulier",
      intitule: Client::INTITULE_OPTIONS.first,
      mail: "paiement-moyen-#{SecureRandom.hex(4)}@test.com"
    )
  end
  let(:profile) { Profile.create!(prenom: "P", nom: "M") }
  let(:commande) do
    Commande.create!(
      client: client,
      profile: profile,
      nom: "Boutique paiement",
      montant: 100,
      devis: false,
      type_locvente: "vente",
      eshop: false
    )
  end

  it "requires moyen" do
    paiement = described_class.new(commande: commande, typepaiement: "prix", montant: 10)

    expect(paiement).not_to be_valid
    expect(paiement.errors[:moyen]).to be_present
  end

  it "accepts a known moyen" do
    paiement = described_class.new(
      commande: commande,
      typepaiement: "prix",
      montant: 10,
      moyen: "espèces"
    )

    expect(paiement).to be_valid
  end

  it "rejects an unknown moyen" do
    paiement = described_class.new(
      commande: commande,
      typepaiement: "prix",
      montant: 10,
      moyen: "CB"
    )

    expect(paiement).not_to be_valid
    expect(paiement.errors[:moyen]).to be_present
  end
end
