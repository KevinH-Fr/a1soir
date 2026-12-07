class Produit < ApplicationRecord
  include ProduitCardPreloadable   # admin: Produit::CARD_INCLUDES
  include PublicProduitPreloadable # public: for_public_listing_cards, for_public_cart_thumbnail

  CATALOGUE_TENUES_MARIAGE_SOIREE = "tenues_mariage_soiree"
  CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS = "costume_epoque_deguisements"
  CATALOGUE_LES_DEUX = "les_deux"
  CATALOGUES = [
    CATALOGUE_TENUES_MARIAGE_SOIREE,
    CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS,
    CATALOGUE_LES_DEUX
  ].freeze

  has_and_belongs_to_many :categorie_produits
  has_and_belongs_to_many :rubrique_costumes, join_table: "produits_rubrique_costumes"

  belongs_to :type_produit, optional: true

  belongs_to :fournisseur, optional: true

  belongs_to :couleur, optional: true
  belongs_to :taille, optional: true

  validates :nom, presence: true
  validates :catalogue, inclusion: { in: CATALOGUES }
  validates :stripe_price_id,   uniqueness: true, allow_nil: true
  validates :stripe_product_id, uniqueness: true, allow_nil: true

  has_many :articles, dependent: :destroy
  has_many :sousarticles, dependent: :destroy

  has_many :ensembles

  has_one_attached :image1
  validate :image1_is_valid

  has_one_attached :video1
  validate :video1_is_valid


  has_many_attached :images
  validate :images_are_valid

  has_one_attached :qr_code

  has_many :demande_cabine_essayage_items, dependent: :restrict_with_exception
  has_many :demande_cabine_essayages, through: :demande_cabine_essayage_items

  before_validation :assign_default_catalogue
  before_validation :sync_catalogue_associations
  before_validation :generate_handle

  before_validation :fix_quantity_for_service
  before_validation :fix_quantity_for_ensemble

  after_create :generate_qr

  after_create :set_default_caution, if: -> { caution.blank? }
  
  # Callback pour initialiser la disponibilité lors de la création d'un produit
  # Calcule la disponibilité à la date du jour et stocke le résultat dans today_availability
  after_create :initialize_today_availability

  # Callback pour recalculer la disponibilité si des champs critiques changent
  # (quantite, ou si le produit devient/passe service/ensemble)
  after_update :recalculate_today_availability_if_needed

  #after_create :set_initial_vente_price

  after_initialize :set_default_poids

  scope :is_ensemble, -> { joins(:type_produit).where(type_produits: { nom: 'ensemble' }) }
  scope :is_service, -> { joins(:categorie_produits).where(categorie_produits: { service: true }) }
  scope :not_service, -> { joins(:categorie_produits).where(categorie_produits: { service: [false, nil] }) }
  scope :actif, -> { where(actif: true) } 
  scope :inactif, -> { where(actif: [false, nil]) }
  scope :eshop_diffusion, -> { where(eshop: true) }
  scope :coups_de_coeur, -> { where(coup_de_coeur: true).order(coup_de_coeur_position: :asc, id: :asc) }
  # Même tri que le catalogue public (/produits) : coups de cœur, puis fraîcheur.
  scope :public_listing_order, -> { order(coup_de_coeur: :desc, updated_at: :desc, id: :desc) }
  scope :en_promotion, -> { 
    where.not(ancien_prixvente: nil)
         .where.not(prixvente: nil)
         .where("ancien_prixvente > 0")
         .where("prixvente < ancien_prixvente")
  }

  scope :by_categorie, ->(categorie) { joins(:categorie_produits).where(categorie_produits: { id: categorie.id }) }
  scope :by_categories, ->(categories_ids) { joins(:categorie_produits).where(categorie_produits: { id: categories_ids }).distinct }
  scope :by_taille, ->(taille) { where(taille: taille) }
  scope :by_couleur, ->(couleur) { where(couleur: couleur) }
  scope :tenues_mariage_soiree, -> { where(catalogue: catalogue_values_for(CATALOGUE_TENUES_MARIAGE_SOIREE)) }
  scope :costume_epoque_deguisements, -> { where(catalogue: catalogue_values_for(CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS)) }
  scope :by_rubriques, ->(rubrique_ids) {
    joins(:rubrique_costumes).where(rubrique_costumes: { id: rubrique_ids }).distinct
  }
  scope :by_fournisseur, ->(fournisseur) { where(fournisseur: fournisseur) }

  # Catalogue public : chaque mot matche un champ, accents pliés, ordre libre.
  PUBLIC_SEARCH_FIELD = :nom_or_description_or_categorie_produits_nom_or_type_produit_nom_or_couleur_nom_or_taille_nom_cont
  PUBLIC_SEARCH_COLUMNS = %w[
    produits.nom
    produits.description
    categorie_produits.nom
    type_produits.nom
    couleurs.nom
    tailles.nom
    rubrique_costumes.nom
  ].freeze

  # Méthode de classe (pas un scope) pour pouvoir appeler le sous-select privé.
  # `all` reprend la relation en cours quand on chaîne : Produit.actif.matching_public_search("robe").
  def self.matching_public_search(term)
    words = AccentFold.words(term)
    return all if words.empty?

    words.reduce(all) do |relation, word|
      relation.where(id: public_search_ids_for_word(word))
    end
  end

  def self.public_search_ids_for_word(word)
    pattern = "%#{sanitize_sql_like(word)}%"
    clauses = PUBLIC_SEARCH_COLUMNS.map { |column| "#{AccentFold.sql(column)} LIKE ? ESCAPE '\\'" }
    unscoped
      .left_joins(:categorie_produits, :type_produit, :couleur, :taille, :rubrique_costumes)
      .where(clauses.join(" OR "), *Array.new(clauses.size, pattern))
      .distinct
      .select(:id)
  end
  private_class_method :public_search_ids_for_word

  # Filtre prix max : tient compte du type (Vente → prixvente, Location → prixlocation).
  scope :by_prixmax, ->(prixmax, type = nil) {
    return all unless prixmax.present?

    case type
    when "Vente"
      where("prixvente > 0 AND prixvente <= ?", prixmax)
    when "Location"
      where("prixlocation > 0 AND prixlocation <= ?", prixmax)
    else
      where("(prixvente > 0 AND prixvente <= ?) OR (prixlocation > 0 AND prixlocation <= ?)", prixmax, prixmax)
    end
  }
  
   # Scope to filter by type (Vente or Location)
   scope :by_type, ->(type) {
    case type
    when "Vente"
      where("prixvente > 0")
    when "Location"
      where("prixlocation > 0")
    else
      all
    end
   }
   
  # filtres analyses
  scope :filtredatedebut, -> (debut) { where("created_at >= ?", debut.beginning_of_day) }
  scope :filtredatefin, -> (fin) { where("created_at <= ?", fin.end_of_day) }

  
  
  def self.catalogue_values_for(catalogue)
    case catalogue.to_s
    when CATALOGUE_TENUES_MARIAGE_SOIREE
      [CATALOGUE_TENUES_MARIAGE_SOIREE, CATALOGUE_LES_DEUX]
    when CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS
      [CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS, CATALOGUE_LES_DEUX]
    else
      [catalogue.to_s]
    end
  end

  def costume_epoque_deguisements?
    catalogue == CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS
  end

  def les_deux?
    catalogue == CATALOGUE_LES_DEUX
  end

  def dans_catalogue_mariage?
    catalogue.in?([CATALOGUE_TENUES_MARIAGE_SOIREE, CATALOGUE_LES_DEUX])
  end

  def dans_catalogue_costume?
    catalogue.in?([CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS, CATALOGUE_LES_DEUX])
  end

  def catalogue_label
    case catalogue
    when CATALOGUE_COSTUME_EPOQUE_DEGUISEMENTS
      "Costumes d'époque et déguisements"
    when CATALOGUE_LES_DEUX
      "Les deux"
    else
      "Tenues de mariage et soirée"
    end
  end

  def full_name
    nom
  end

  def assign_default_catalogue
    self.catalogue = CATALOGUE_TENUES_MARIAGE_SOIREE if catalogue.blank?
  end

  # Une pièce d'époque seule ne porte pas les catégories mariage.
  # Une tenue de mariage seule ne porte pas de rubrique.
  # Une fiche des deux catalogues garde les deux.
  def sync_catalogue_associations
    return if les_deux?

    if costume_epoque_deguisements?
      self.categorie_produit_ids = [] if categorie_produit_ids.any?
    elsif rubrique_costume_ids.any?
      self.rubrique_costume_ids = []
    end
  end

  def full_name_and_taille
    taille.present? ? "#{full_name} - #{taille.nom}" : full_name
  end

  def default_image
    if image1.attached?
      image1
    else
      '/images/no_photo.png'
    end
  end

  def default_image_white
    if image1.attached?
      image1
    else
      '/images/no_photo_white.png'
    end
  end

  def nom_ref_couleur_taille 
    [nom, reffrs, couleur&.nom, taille&.nom].compact.join(' | ')
  end 

  def nom_couleur_taille
    [nom, couleur&.nom, taille&.nom].compact.join(' | ')
  end
  
  # Méthodes pour gérer les promotions
  def en_promotion?
    ancien_prixvente.present? && ancien_prixvente > 0 && prixvente.present? && prixvente < ancien_prixvente
  end

  # Un seul tarif strictement positif : nil et 0 comptent comme absents.
  def location_seule?
    prixlocation.to_f > 0 && prixvente.to_f <= 0
  end

  def vente_seule?
    prixvente.to_f > 0 && prixlocation.to_f <= 0
  end

  # Trouve des produits similaires basés sur les catégories communes ou la même couleur
  # Utilise SimilarProductsService pour la logique métier
  def similar_products(limit: 4)
    SimilarProductsService.new(self, limit: limit).call
  end

  def generate_qr
      GenerateQr.call(self)
  end

  def self.ransackable_attributes(auth_object = nil)
    ["categorie_produit_id", "caution", "couleur_id", "created_at", 
      "dateachat", "description", "handle", "id", "id_value", "nom", 
      "prixachat", "prixlocation", "prixvente", "quantite", "reffrs", 
      "taille_id", "fournisseur_id", "updated_at"]
  end

  def self.ransackable_associations(auth_object = nil)
    super +  ["articles", "categorie_produits", "couleur", "ensembles", 
              "fournisseur", "taille", "type_produit"]
  end

  # def self.ransackable_associations(auth_object = nil)
  #   ["couleur", "taille", "fournisseur", "categorie_produits", "type_produit", "articles", "ensembles"]
  # end

  def to_builder
    Jbuilder.new do |json|
      json.price stripe_price_id
      json.quantity 1
    end
  end


  #gestion stock du produit

  def is_service?
    categorie_produits.where(service: true).exists?
  end

  def is_ensemble?
    type_produit.nom == 'ensemble' if type_produit
  end
  
  def total_vendus_boutique
    total_quantite = Article.joins(:commande, :produit)
  #  .merge(Produit.not_service)
    .merge(Commande.hors_devis)
    .where(commandes: { eshop: [false, nil] })
    .vente_only
    .where(produit_id: id)
    .sum(:quantite)

    total_quantite += Sousarticle.joins(article: [:commande, :produit])
    .where(produit_id: id)
  #  .merge(Produit.not_service)
    .merge(Commande.hors_devis)
    .where(commandes: { eshop: [false, nil] })
    .vente_only
    .count

    total_quantite
  
  end
  
  def total_vendus_eshop

    # Stripe payments (only if marked as 'paid')
    total_quantite = StripePaymentItem
    .not_refunded
    .joins(stripe_payment: :commande)
    .where(stripe_payments: { status: 'paid' }, produit_id: id)
    .merge(Commande.hors_devis)
    .where(commandes: { eshop: true })
    .count

    total_quantite
  
  end

  def statut_disponibilite(datedebut, datefin)
    
    if self.is_service? || self.is_ensemble?
      initial_stock = 1
      loues_a_date = 0
      vendus = 0
      vendus_eshop = 0
      disponibles = 1
    else
      loues_a_date = Article.joins(:commande)
                            .where(produit_id: id)
                            .where("commandes.debutloc <= ? AND commandes.finloc >= ?", datedebut, datefin)
                            .merge(Commande.hors_devis)                         
                            .location_only.sum(:quantite).to_i
  
      loues_a_date += Sousarticle.joins(article: :commande)
                                .where(produit_id: id)
                                .merge(Commande.hors_devis)
                                .where("commandes.debutloc <= ? AND commandes.finloc >= ?", datedebut, datefin)
                                .location_only.sum(:quantite).to_i

      initial_stock = self.quantite.to_i
      vendus = total_vendus_boutique + total_vendus_eshop
    end

    disponibles = initial_stock - (loues_a_date + vendus)
  
      # returning a hash with all the necessary keys
      {
        produit_id: id,
        nom: nom,
        datedebut: datedebut,
        datefin: datefin,
        initial: initial_stock,
        loues_a_date: loues_a_date,
        vendus: vendus,
        vendus_eshop: total_vendus_eshop,
        disponibles: disponibles,
        statut: disponibles > 0 ? "disponible" : "indisponible"
      }
  end

  def hard_destroy_allowed?
    return false if actif?
    return false if articles.exists?
    return false if sousarticles.exists?
    return false if StripePaymentItem.where(produit_id: id).exists?

    true
  end

  # Méthode publique pour calculer et mettre à jour today_availability
  # Utilisée par le job quotidien et les callbacks
  # Calcule la disponibilité à la date du jour et met à jour le champ today_availability
  def update_today_availability(datedebut = Time.current, datefin = Time.current)
    return if destroyed?

    statut = statut_disponibilite(datedebut, datefin)
    disponible = statut[:disponibles] > 0
    
    # Mise à jour directe de la colonne pour éviter les callbacks infinis
    update_column(:today_availability, disponible)
    
    disponible
  end

  

  private

  # def set_initial_vente_price
  #   if prixachat && AdminParameter.first
  #     montant_vente = prixachat * (1 + AdminParameter.first.tx_tva.to_f / 100) * AdminParameter.first.coef_prix_achat_vente
  #     self.update(prixvente: montant_vente )
  #   end
  # end

  def generate_handle
    # handle used to regroup products for colors and tailles
    # quid utiliser nom ou reffrs
    return unless nom

    # Use ActiveSupport's parameterize method to generate the handle
    self.handle = nom.parameterize
  end

  def fix_quantity_for_service 
    #if produit is a service empty the quantity
    if categorie_produits.first&.service 
      self.quantite = 1
    end
  end

  def fix_quantity_for_ensemble
    #if produit is an ebsemble empty the quantity
    if type_produit&.nom == "ensemble" 
      self.quantite = 1
    end
  end

  def image1_is_valid
    return unless image1.attached?

    if image1.byte_size > 5.megabytes
      errors.add(:image1, :file_too_big, max: "5 Mo")
    end

    unless image1.content_type.in?(%w[image/jpeg image/png image/gif image/jpg image/webp])
      errors.add(:image1, :file_invalid_image)
    end
  end

  def video1_is_valid
    return unless video1.attached?

    if video1.byte_size > 50.megabytes
      errors.add(:video1, :file_too_big, max: "50 Mo")
    end

    unless video1.content_type.in?(%w[video/mp4 video/webm video/quicktime])
      errors.add(:video1, :file_invalid_video)
    end
  end

  def images_are_valid
    return unless images.attached? && images.any?

    images.each do |image|
      if image.byte_size > 5.megabytes
        errors.add(:images, :file_too_big_named, filename: image.filename.to_s, max: "5 Mo")
      end

      unless image.content_type.in?(%w[image/jpeg image/png image/gif image/jpg image/webp])
        errors.add(:images, :file_invalid_image_named, filename: image.filename.to_s)
      end
    end
  end

  def set_default_poids
    self.poids ||= 1000
  end

  def set_default_caution
    return unless prixlocation.present?
    update_column(:caution, (prixlocation.to_f * 3.5).round)
  end

  # Callback : Initialise la disponibilité lors de la création d'un produit
  # Calcule la disponibilité à la date du jour et stocke le résultat
  def initialize_today_availability
    update_today_availability
  end

  # Callback : Recalcule la disponibilité si des champs critiques ont changé
  # Se déclenche si :
  # - quantite a changé (affecte le stock initial)
  # - Le produit est devenu/passé service ou ensemble (logique différente)
  def recalculate_today_availability_if_needed
    # Vérifier si quantite a changé
    if saved_change_to_quantite?
      update_today_availability
      return
    end
    
    # Vérifier si le produit est devenu/passé service ou ensemble
    # On vérifie en comparant avec les catégories et type_produit
    # Note: Cette vérification est approximative, le job quotidien servira de filet de sécurité
    if saved_change_to_type_produit_id?
      update_today_availability
      return
    end
    
  end

end
