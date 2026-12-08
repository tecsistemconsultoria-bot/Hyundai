#Include "Protheus.ch"
#Include "FWMVCDef.ch"

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 08/12/2026
Uso: Glovis
Tipo: Atualizações
Rotina: Financeiro
Função: GLHSAP08
Info: Tela de rastreio dos Logs Hyundai (tabela ZZL), com legenda
      pelo campo ZZL_STATUS.
      Também tem as funções de gravação do log, usadas pelos outros
      fontes: U_GLH08LOG, função única que grava o log na ZZL.
      U_GLH08CBX devolve a lista de opções do campo ZZL_EVENTO.
************************************************************************/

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

/*
MenuDef - botões da tela. Log não se altera, então só tem Visualizar e Legenda.
*/
Static Function MenuDef()
	Local aRotina := {}

	ADD OPTION aRotina TITLE "Visualizar" ACTION "VIEWDEF.GLHSAP08" OPERATION MODEL_OPERATION_VIEW ACCESS 0
	ADD OPTION aRotina TITLE "Legenda"    ACTION "U_GLH08LEG"       OPERATION 6                    ACCESS 0

Return aRotina

/*
ModelDef - modelo de dados (regra) da tabela ZZL
*/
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

/*
ViewDef - visão (tela) da tabela ZZL
*/
Static Function ViewDef()
	Local oModel  := FWLoadModel("GLHSAP08")
	Local oStrZZL := FWFormStruct(2, "ZZL")
	Local oView   := FWFormView():New()

	oView:SetModel(oModel)
	oView:AddField("VIEW_ZZL", oStrZZL, "ZZLMASTER")

	oView:CreateHorizontalBox("TELA", 100)
	oView:SetOwnerView("VIEW_ZZL", "TELA")

Return oView

/*
GLH08LEG - mostra a janela com o significado das cores
*/
User Function GLH08LEG()
	Local aLegenda := {}

	aAdd(aLegenda, {"BR_VERDE"   , "Sucesso" })
	aAdd(aLegenda, {"BR_VERMELHO", "Erro"    })
	aAdd(aLegenda, {"BR_AMARELO" , "Pendente"})

	BrwLegenda("Logs Hyundai", "Legenda", aLegenda)

Return Nil

/*
GLH08CBX - lista de opções do campo ZZL_EVENTO

No dicionário (SX3), em Lista Opções do ZZL_EVENTO, fica só:
   #U_GLH08CBX()
Assim a lista não tem o limite de 128 caracteres do campo.
Para criar um evento novo, é só incluir aqui e recompilar.
*/
User Function GLH08CBX()

	Local cOpcoes := ""

	cOpcoes += "01=API Doc Send;"
	cOpcoes += "02=Criar Receber;"
	cOpcoes += "03=Criar Pagar;"
	cOpcoes += "04=Baixa Receber;"
	cOpcoes += "05=Baixa Pagar;"
	cOpcoes += "06=Cliente;"
	cOpcoes += "07=Fornecedor;"
	cOpcoes += "08=Grava Doc Approval;"
	cOpcoes += "09=Grava Doc Send"

Return cOpcoes

/*
GLH08LOG - grava um registro de log na ZZL

Parâmetros:
 cEvento   - código do evento (lista em U_GLH08CBX)
 cStatus   - 1=Sucesso;2=Erro;3=Pendente
 cMsg      - resumo do retorno (vai para o ZZL_MSG)
 cTabela   - tabela do registro de origem (SE1, SE2, SA1, SA2, CT2...)
 cFilOri   - filial do registro de origem
 cChave    - chave legível do registro
 xRecno    - RECNO do registro de origem (número ou texto; 0 = sem recno)
 xLogEnv   - conteúdo enviado (Memo). Pode ser texto ou o array do
             ExecAuto { {"CAMPO", valor, ...} }, que vira texto
 xLogRes   - conteúdo recebido / resultado (Memo). Texto ou array
 cOrigem   - quem gerou o log (nome do fonte/job)

Retorno: .T. gravou / .F. não gravou
*/
User Function GLH08LOG(cEvento, cStatus, cMsg, cTabela, cFilOri, cChave, xRecno, xLogEnv, xLogRes, cOrigem)

	Local aArea  := GetArea()
	Local cCod   := ""
	Local cRecno := ""

	Default cEvento := ""
	Default cStatus := "3"
	Default cMsg    := ""
	Default cTabela := ""
	Default cFilOri := ""
	Default cChave  := ""
	Default xRecno  := 0
	Default xLogEnv := ""
	Default xLogRes := ""
	Default cOrigem := FunName()

	// Sem a tabela no dicionário não tem onde gravar
	If !AliasInDic("ZZL")
		ConOut("[GLH08LOG] Tabela ZZL nao existe no dicionario. Log nao gravado.")
		RestArea(aArea)
		Return .F.
	EndIf

	// O recno pode chegar como número ou texto
	If ValType(xRecno) == "N"
		cRecno := IIf(xRecno > 0, cValToChar(xRecno), "")
	ElseIf ValType(xRecno) == "C"
		cRecno := AllTrim(xRecno)
	EndIf

	DbSelectArea("ZZL")

	cCod := GetSXENum("ZZL", "ZZL_COD")

	RecLock("ZZL", .T.)
		ZZL->ZZL_FILIAL := xFilial("ZZL")
		ZZL->ZZL_COD    := cCod
		ZZL->ZZL_EVENTO := cEvento
		ZZL->ZZL_STATUS := cStatus
		ZZL->ZZL_MSG    := Left(StrTran(AllTrim(cMsg), CRLF, " "), TamSX3("ZZL_MSG")[1])
		ZZL->ZZL_TABELA := cTabela
		ZZL->ZZL_FILORI := cFilOri
		ZZL->ZZL_CHAVE  := Left(cChave , TamSX3("ZZL_CHAVE")[1])
		ZZL->ZZL_RECNO  := Left(cRecno , TamSX3("ZZL_RECNO")[1])
		ZZL->ZZL_DATA   := Date()
		ZZL->ZZL_HORA   := Time()
		ZZL->ZZL_ORIGEM := Left(cOrigem, TamSX3("ZZL_ORIGEM")[1])
		ZZL->ZZL_LOGENV := TxtLog(xLogEnv)
		ZZL->ZZL_LOGRES := TxtLog(xLogRes)
	ZZL->(MsUnlock())

	// Confirma o número usado, senão o próximo log pega o mesmo código
	ConfirmSX8()

	RestArea(aArea)

Return .T.

/*
TxtLog - prepara o conteúdo dos campos Memo do log.
Se vier texto, devolve como está. Se vier um array
{ {"CAMPO", valor, ...}, ... } (como o do ExecAuto),
devolve uma linha por campo: CAMPO: valor
*/
Static Function TxtLog(xConteudo)

	Local cTxt := ""
	Local nI   := 0

	If ValType(xConteudo) == "C"
		Return xConteudo
	EndIf

	If ValType(xConteudo) <> "A"
		Return ""
	EndIf

	For nI := 1 To Len(xConteudo)
		If ValType(xConteudo[nI]) == "A" .And. Len(xConteudo[nI]) >= 2
			cTxt += AllTrim(cValToChar(xConteudo[nI][1])) + ": " + AllTrim(cValToChar(xConteudo[nI][2])) + CRLF
		EndIf
	Next nI

Return cTxt
