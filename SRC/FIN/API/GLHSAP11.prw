#Include "Protheus.ch"
#Include "FWMVCDef.ch"

// Guarda o código escolhido na consulta padrão do ZZK_CODIGO
Static cRetF3Cod := ""

/*/{Protheus.doc} GLHSAP11
Cadastro de Aprovadores de Clientes/Fornecedores (Hyundai)
Cabeçalho: ZZK (cliente ou fornecedor)
Itens....: ZZI (aprovadores por nível 1, 2 e 3)
Regra....: com código/loja, a alçada vale só para aquele cliente/fornecedor.
           Sem código e loja, é a alçada geral do tipo, usada por quem não
           tem alçada própria (a escolha é feita no GLHSAP09 - BuscaAlc)
@type User Function
/*/
User Function GLHSAP11()
    Local oBrowse := FWMBrowse():New()

    oBrowse:SetAlias("ZZK")
    oBrowse:SetDescription("Aprovadores de Clientes/Fornecedores")
    oBrowse:AddLegend("ZZK->ZZK_TIPO == 'C'", "BLUE"  , "Cliente")
    oBrowse:AddLegend("ZZK->ZZK_TIPO == 'F'", "ORANGE", "Fornecedor")
    oBrowse:Activate()
Return

//-------------------------------------------------------------------
// Menu (Incluir, Alterar, Visualizar, Excluir...)
//-------------------------------------------------------------------
Static Function MenuDef()
Return FWMVCMenu("GLHSAP11")

//-------------------------------------------------------------------
// Modelo de dados (regras)
//-------------------------------------------------------------------
Static Function ModelDef()
    Local oStruZZK := FWFormStruct(1, "ZZK")
    Local oStruZZI := FWFormStruct(1, "ZZI")
    Local aGat     := {}
    Local oModel   := MPFormModel():New("GLH11MDL", /*bPre*/, {|oMdl| VldTudo(oMdl)})

    // Id gerado sozinho na inclusão (não depende do dicionário)
    oStruZZK:SetProperty("ZZK_ID", MODEL_FIELD_INIT, {|| GetSXENum("ZZK", "ZZK_ID",, 2)})

    // Campos preenchidos por gatilho: o modelo precisa aceitar a gravação
    // (na tela eles continuam só leitura, ver ViewDef)
    oStruZZK:SetProperty("ZZK_NOME"  , MODEL_FIELD_WHEN, {|| .T.})
    oStruZZI:SetProperty("ZZI_NOMAPR", MODEL_FIELD_WHEN, {|| .T.})
    oStruZZI:SetProperty("ZZI_EMAIL" , MODEL_FIELD_WHEN, {|| .T.})

    // Código e loja não são obrigatórios: em branco = alçada geral do tipo
    oStruZZK:SetProperty("ZZK_CODIGO", MODEL_FIELD_OBRIGAT, .F.)
    oStruZZK:SetProperty("ZZK_LOJA"  , MODEL_FIELD_OBRIGAT, .F.)

    // Gatilhos da Razão Social (Tipo, Código e Loja)
    AddGatNome(oStruZZK, "ZZK_TIPO")
    AddGatNome(oStruZZK, "ZZK_CODIGO")
    AddGatNome(oStruZZK, "ZZK_LOJA")

    // Cabeçalho
    oModel:AddFields("ZZKMASTER", /*cOwner*/, oStruZZK)
    oModel:SetPrimaryKey({"ZZK_FILIAL", "ZZK_ID"})

    // Gatilhos do aprovador (nome e e-mail)
    aGat := FwStruTrigger("ZZI_APROV", "ZZI_NOMAPR", "UsrFullName(FwFldGet('ZZI_APROV'))", .F.)
    oStruZZI:AddTrigger(aGat[1], aGat[2], aGat[3], aGat[4])
    aGat := FwStruTrigger("ZZI_APROV", "ZZI_EMAIL", "UsrRetMail(FwFldGet('ZZI_APROV'))", .F.)
    oStruZZI:AddTrigger(aGat[1], aGat[2], aGat[3], aGat[4])

    // Itens
    oModel:AddGrid("ZZIDETAIL", "ZZKMASTER", oStruZZI)

    // Ligação cabeçalho x itens (pelo ID)
    oModel:SetRelation("ZZIDETAIL", {;
        {"ZZI_FILIAL", "xFilial('ZZI')"},;
        {"ZZI_ID"    , "ZZK_ID"} }, ZZI->(IndexKey(1)))

    // Não deixa o mesmo aprovador repetido no mesmo nível
    oModel:GetModel("ZZIDETAIL"):SetUniqueLine({"ZZI_NIVEL", "ZZI_APROV"})

    oModel:SetDescription("Aprovadores de Clientes/Fornecedores")
    oModel:GetModel("ZZKMASTER"):SetDescription("Cliente/Fornecedor")
    oModel:GetModel("ZZIDETAIL"):SetDescription("Aprovadores")
Return oModel

//-------------------------------------------------------------------
// Cria o gatilho Campo -> ZZK_NOME
//-------------------------------------------------------------------
Static Function AddGatNome(oStruZZK, cCampo)
    Local aGat := FwStruTrigger(cCampo, "ZZK_NOME", 'U_GLH11NOM("G")', .F.)

    oStruZZK:AddTrigger(aGat[1], aGat[2], aGat[3], aGat[4])
Return

//-------------------------------------------------------------------
// Visão (tela)
//-------------------------------------------------------------------
Static Function ViewDef()
    Local oModel   := FWLoadModel("GLHSAP11")
    Local oStruZZK := FWFormStruct(2, "ZZK")
    Local oStruZZI := FWFormStruct(2, "ZZI")
    Local oView    := FWFormView():New()

    // O ID do item é preenchido sozinho pela ligação, não precisa aparecer
    oStruZZI:RemoveField("ZZI_ID")

    // Campos preenchidos pelo sistema: só leitura na tela
    oStruZZK:SetProperty("ZZK_NOME"  , MVC_VIEW_CANCHANGE, .F.)
    oStruZZI:SetProperty("ZZI_NOMAPR", MVC_VIEW_CANCHANGE, .F.)
    oStruZZI:SetProperty("ZZI_EMAIL" , MVC_VIEW_CANCHANGE, .F.)

    oView:SetModel(oModel)
    oView:AddField("VIEW_ZZK", oStruZZK, "ZZKMASTER")
    oView:AddGrid("VIEW_ZZI" , oStruZZI, "ZZIDETAIL")

    oView:CreateHorizontalBox("SUPERIOR", 30)
    oView:CreateHorizontalBox("INFERIOR", 70)

    oView:SetOwnerView("VIEW_ZZK", "SUPERIOR")
    oView:SetOwnerView("VIEW_ZZI", "INFERIOR")

    oView:EnableTitleView("VIEW_ZZK", "Cliente/Fornecedor")
    oView:EnableTitleView("VIEW_ZZI", "Aprovadores")

    // Numera o item sozinho (001, 002...)
    oView:AddIncrementField("VIEW_ZZI", "ZZI_ITEM")
Return oView

//-------------------------------------------------------------------
// Validação ao confirmar (TudoOk)
//-------------------------------------------------------------------
Static Function VldTudo(oModel)
    Local lRet    := .T.
    Local aArea   := GetArea()
    Local nOper   := oModel:GetOperation()
    Local oMaster := oModel:GetModel("ZZKMASTER")
    Local cTipo   := oMaster:GetValue("ZZK_TIPO")
    Local cCodigo := PadR(oMaster:GetValue("ZZK_CODIGO"), TamSX3("ZZK_CODIGO")[1])
    Local cLoja   := PadR(oMaster:GetValue("ZZK_LOJA"), TamSX3("ZZK_LOJA")[1])
    Local lGeral  := Empty(cCodigo) .And. Empty(cLoja)
    Local cId     := oMaster:GetValue("ZZK_ID")

    If nOper == MODEL_OPERATION_INSERT .Or. nOper == MODEL_OPERATION_UPDATE

        // 1) Em branco = alçada geral. Preenchido, o cliente/fornecedor precisa existir
        If lGeral
            lRet := .T.
        ElseIf Empty(cCodigo) .Or. Empty(cLoja)
            Help(,, "GLHSAP11",, "Preencha o código e a loja, ou deixe os dois em branco para a alçada geral.", 1, 0)
            lRet := .F.
        ElseIf cTipo == "C"
            SA1->(DbSetOrder(1)) // A1_FILIAL+A1_COD+A1_LOJA
            If !SA1->(DbSeek(xFilial("SA1") + PadR(cCodigo, TamSX3("A1_COD")[1]) + PadR(cLoja, TamSX3("A1_LOJA")[1])))
                Help(,, "GLHSAP11",, "Cliente " + AllTrim(cCodigo) + "/" + AllTrim(cLoja) + " não encontrado.", 1, 0)
                lRet := .F.
            EndIf
        Else
            SA2->(DbSetOrder(1)) // A2_FILIAL+A2_COD+A2_LOJA
            If !SA2->(DbSeek(xFilial("SA2") + PadR(cCodigo, TamSX3("A2_COD")[1]) + PadR(cLoja, TamSX3("A2_LOJA")[1])))
                Help(,, "GLHSAP11",, "Fornecedor " + AllTrim(cCodigo) + "/" + AllTrim(cLoja) + " não encontrado.", 1, 0)
                lRet := .F.
            EndIf
        EndIf

        // 2) Não pode ter dois cabeçalhos para o mesmo cliente/fornecedor,
        //    nem duas alçadas gerais do mesmo tipo
        If lRet
            ZZK->(DbSetOrder(1)) // ZZK_FILIAL+ZZK_TIPO+ZZK_CODIGO+ZZK_LOJA
            If ZZK->(DbSeek(xFilial("ZZK") + cTipo + cCodigo + cLoja)) .And. ZZK->ZZK_ID != cId
                Help(,, "GLHSAP11",, IIF(lGeral, "Já existe uma alçada geral de ", "Já existe cadastro de aprovadores para este ") + IIF(cTipo == "C", "cliente", "fornecedor") + " (ID " + ZZK->ZZK_ID + ").", 1, 0)
                lRet := .F.
            EndIf
        EndIf

    EndIf

    RestArea(aArea)
Return lRet

/*/{Protheus.doc} GLH11NOM
Retorna a razão social do cliente/fornecedor da ZZK (campo virtual ZZK_NOME)
@param cOrigem "I" = inicializador padrão
               "B" = inicializador do browse
               "G" = gatilho (lê o que está sendo digitado na tela)
/*/
User Function GLH11NOM(cOrigem)
    Local nTam    := TamSX3("ZZK_NOME")[1]
    Local cNome   := ""
    Local cTipo   := ""
    Local cCodigo := ""
    Local cLoja   := ""

    Default cOrigem := "I"

    If cOrigem == "G"
        // Gatilho: pega os valores que estão na tela
        cTipo   := FwFldGet("ZZK_TIPO")
        cCodigo := FwFldGet("ZZK_CODIGO")
        cLoja   := FwFldGet("ZZK_LOJA")
    Else
        // Na inclusão ainda não tem cliente/fornecedor, volta em branco
        If cOrigem == "I" .And. Type("INCLUI") == "L" .And. INCLUI
            Return Space(nTam)
        EndIf
        cTipo   := ZZK->ZZK_TIPO
        cCodigo := ZZK->ZZK_CODIGO
        cLoja   := ZZK->ZZK_LOJA
    EndIf

    // Sem código e loja: alçada geral do tipo
    If !Empty(cTipo) .And. Empty(cCodigo) .And. Empty(cLoja)
        Return PadR("ALÇADA GERAL", nTam)
    EndIf

    If Empty(cCodigo) .Or. Empty(cLoja)
        Return Space(nTam)
    EndIf

    If cTipo == "C"
        cNome := Posicione("SA1", 1, xFilial("SA1") + PadR(cCodigo, TamSX3("A1_COD")[1]) + PadR(cLoja, TamSX3("A1_LOJA")[1]), "A1_NOME")
    ElseIf cTipo == "F"
        cNome := Posicione("SA2", 1, xFilial("SA2") + PadR(cCodigo, TamSX3("A2_COD")[1]) + PadR(cLoja, TamSX3("A2_LOJA")[1]), "A2_NOME")
    EndIf

Return PadR(cNome, nTam)


/*/{Protheus.doc} GLH11F3
Consulta padrão do ZZK_CODIGO (SXB GLHCF): abre SA1 ou SA2 conforme o Tipo
/*/
User Function GLH11F3()
    Local lRet   := .F.
    Local cTipo  := FwFldGet("ZZK_TIPO")
    Local cLoja  := ""
    Local oModel := FWModelActive()

    cRetF3Cod := ""

    If cTipo == "F"
        lRet := ConPad1(,,, "SA2")
        If lRet
            cRetF3Cod := SA2->A2_COD
            cLoja     := SA2->A2_LOJA
        EndIf
    Else
        lRet := ConPad1(,,, "SA1")
        If lRet
            cRetF3Cod := SA1->A1_COD
            cLoja     := SA1->A1_LOJA
        EndIf
    EndIf

    // Já preenche a loja do registro escolhido
    If lRet .And. oModel != Nil
        oModel:SetValue("ZZKMASTER", "ZZK_LOJA", cLoja)
    EndIf
Return lRet

/*/{Protheus.doc} GLH11RET
Retorno da consulta GLHCF (código escolhido)
/*/
User Function GLH11RET()
Return cRetF3Cod
