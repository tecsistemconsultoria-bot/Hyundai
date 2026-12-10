#Include "Protheus.ch"
#Include "FWMVCDef.ch"

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 10/12/2026
Uso: Glovis
Tipo: Atualizações
Rotina: Financeiro
Função: GLHSAP08
Info: Tela de consulta dos Envios SAP (tabela ZZJ), gravados pelo
      GLHSAP02: uma linha por item enviado para a API Posted Docs,
      com o retorno. Legenda pelo campo ZZJ_STATUS.
      A tela é só de consulta: quem grava a ZZJ é o GLHSAP02.
************************************************************************/

User Function GLHSAP08()
	Local oBrowse := FWMBrowse():New()

	oBrowse:SetAlias("ZZJ")
	oBrowse:SetDescription("Envios SAP")

	// Legenda pelo campo ZZJ_STATUS
	oBrowse:AddLegend("ZZJ->ZZJ_STATUS == '1'", "GREEN", "Enviado")
	oBrowse:AddLegend("ZZJ->ZZJ_STATUS == '2'", "RED"  , "Erro"   )

	oBrowse:Activate()

Return Nil

/*
MenuDef - botões da tela. O envio não se altera pela tela,
então só tem Visualizar e Legenda.
*/
Static Function MenuDef()
	Local aRotina := {}

	ADD OPTION aRotina TITLE "Visualizar" ACTION "VIEWDEF.GLHSAP08" OPERATION MODEL_OPERATION_VIEW ACCESS 0
	ADD OPTION aRotina TITLE "Legenda"    ACTION "U_GLH08LEG"       OPERATION 6                    ACCESS 0

Return aRotina

/*
ModelDef - modelo de dados (regra) da tabela ZZJ
*/
Static Function ModelDef()
	Local oModel  := Nil
	Local oStrZZJ := FWFormStruct(1, "ZZJ")

	// O ID do modelo precisa ser diferente do nome da função
	oModel := MPFormModel():New("GLHSAP8M")

	oModel:AddFields("ZZJMASTER", /*cOwner*/, oStrZZJ)
	oModel:SetPrimaryKey({"ZZJ_FILIAL", "ZZJ_IFNUM", "ZZJ_IFITM"})

	oModel:SetDescription("Envios SAP")
	oModel:GetModel("ZZJMASTER"):SetDescription("Envio")

Return oModel

/*
ViewDef - visão (tela) da tabela ZZJ
*/
Static Function ViewDef()
	Local oModel  := FWLoadModel("GLHSAP08")
	Local oStrZZJ := FWFormStruct(2, "ZZJ")
	Local oView   := FWFormView():New()

	oView:SetModel(oModel)
	oView:AddField("VIEW_ZZJ", oStrZZJ, "ZZJMASTER")

	oView:CreateHorizontalBox("TELA", 100)
	oView:SetOwnerView("VIEW_ZZJ", "TELA")

Return oView

/*
GLH08LEG - mostra a janela com o significado das cores
*/
User Function GLH08LEG()
	Local aLegenda := {}

	aAdd(aLegenda, {"BR_VERDE"   , "Enviado"})
	aAdd(aLegenda, {"BR_VERMELHO", "Erro"   })

	BrwLegenda("Envios SAP", "Legenda", aLegenda)

Return Nil
