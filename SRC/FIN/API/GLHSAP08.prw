#Include "Protheus.ch"
#Include "FWMVCDef.ch"

/*/{Protheus.doc} GLHSAP08
Tela de rastreio dos Logs Hyundai (tabela ZZL)
Mostra os logs das integrações com legenda pelo campo ZZL_STATUS.
@type  User Function
@author Nicolas B Fernandes
@since 08/12/2026
/*/
User Function GLHSAP08()
	Local oBrowse := FWMBrowse():New()

	oBrowse:SetAlias("ZZL")
	oBrowse:SetDescription("Logs Hyundai")

	// Legenda pelo campo ZZL_STATUS
	oBrowse:AddLegend("ZZL->ZZL_STATUS == '1'", "GREEN" , "Sucesso" )
	oBrowse:AddLegend("ZZL->ZZL_STATUS == '2'", "RED"   , "Erro"    )
	oBrowse:AddLegend("ZZL->ZZL_STATUS == '3'", "YELLOW", "Pendente")

	oBrowse:Activate()

Return Nil

/*/{Protheus.doc} MenuDef
Botões da tela. Log não se altera, então só tem Visualizar e Legenda.
/*/
Static Function MenuDef()
	Local aRotina := {}

	ADD OPTION aRotina TITLE "Visualizar" ACTION "VIEWDEF.GLHSAP08" OPERATION MODEL_OPERATION_VIEW ACCESS 0
	ADD OPTION aRotina TITLE "Legenda"    ACTION "U_GLH08LEG"       OPERATION 6                    ACCESS 0

Return aRotina

/*/{Protheus.doc} ModelDef
Modelo de dados (regra) da tabela ZZL
/*/
Static Function ModelDef()
	Local oModel  := Nil
	Local oStrZZL := FWFormStruct(1, "ZZL")

	// O ID do modelo precisa ser diferente do nome da função
	oModel := MPFormModel():New("GLHSAP8M")

	oModel:AddFields("ZZLMASTER", /*cOwner*/, oStrZZL)
	oModel:SetPrimaryKey({"ZZL_FILIAL", "ZZL_COD"})

	oModel:SetDescription("Logs Hyundai")
	oModel:GetModel("ZZLMASTER"):SetDescription("Log")

Return oModel

/*/{Protheus.doc} ViewDef
Visão (tela) da tabela ZZL
/*/
Static Function ViewDef()
	Local oModel  := FWLoadModel("GLHSAP08")
	Local oStrZZL := FWFormStruct(2, "ZZL")
	Local oView   := FWFormView():New()

	oView:SetModel(oModel)
	oView:AddField("VIEW_ZZL", oStrZZL, "ZZLMASTER")

	oView:CreateHorizontalBox("TELA", 100)
	oView:SetOwnerView("VIEW_ZZL", "TELA")

Return oView

/*/{Protheus.doc} GLH08LEG
Mostra a janela com o significado das cores
/*/
User Function GLH08LEG()
	Local aLegenda := {}

	aAdd(aLegenda, {"BR_VERDE"   , "Sucesso" })
	aAdd(aLegenda, {"BR_VERMELHO", "Erro"    })
	aAdd(aLegenda, {"BR_AMARELO" , "Pendente"})

	BrwLegenda("Logs Hyundai", "Legenda", aLegenda)

Return Nil
