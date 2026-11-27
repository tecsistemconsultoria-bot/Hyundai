#Include 'Protheus.ch'
#Include 'Parmtype.ch'

/***********************************************************************
Autor: Vinicius N. de Oliveira
Data: 03/12/2024
Consultoria: TOTVS Anikel
Uso: MMFoods São Paulo
Tipo: Ponto de Entrada
Rotina: Estoque 
Função: MT250TOK
Info:  Valida valor digitado ou tela toda
************************************************************************/
User Function MT250TOK()

	//Local nQtdReal   := 0
	//Local nQtdTotOP  := Posicione("SC2",1,xFilial("SD3")+M->D3_OP,"C2_QUANT")
	//Local nQtdProduz := Posicione("SC2",1,xFilial("SD3")+M->D3_OP,"C2_QUJE")
	//Local nQtdSaldo  := nQtdTotOP - nQtdProduz
	//Local nQtdConv   := Posicione("SB1",1,xFilial("SB1")+M->D3_COD,"B1_CONV")
	//Local nSaldoOP   := nQtdSaldo / nQtdConv //Saldo na segunda UM 
	Local lRet       := .T.

	//Conversão de Pacote para KG - Redefinição de valores
	//nQtdReal := M->D3_QUANT / nQtdConv //Redefino a variável com a quantidade informada de Pacote para KG
	//nQtdReal := nQtdReal * nQtdConv
	//---

	/*If nQtdReal > nQtdSaldo

		lRet := .F.

		MsgAlert("Quantidade informada é maior que o saldo da OP: "+cValToChar(nSaldoOP))
	
	Endif*/

Return(lRet)
