/*==========================================================
API SAP - Posted Docs - FATURAS (tipo FT)
Faturas de CTe a receber (SE1) e a pagar (SE2), uma linha por CTe,
com os campos no nome da API. É a terceira query da divisão:
  API_SAP_PAGAR.sql   -> a pagar, sem fatura
  API_SAP_RECEBER.sql -> a receber, sem fatura
  API_SAP_FATURAS.sql -> só faturas (esta)

  REC: fatura a receber (SE1) -> CTes da Glovis (DT6)
  PAY: fatura a pagar   (SE2) -> títulos -> CTe da transportadora (SF1)
       -> XML (CKO) -> CTe da Glovis (DT6)

Regras:
  - Período pela data de EMISSÃO da fatura (E1_EMISSAO / E2_EMISSAO)
  - Só fatura em aberto (saldo > 0)
  - Fatura que veio do SAP (prefixo MV_XAPRPRF) não volta

Baseada em CTE\CTE_FATURAS_PAGAR_RECEBER_API.sql (que é fixa
em uma fatura). Ajuste o sufixo de empresa (010) conforme o ambiente.
=============================================================*/

DECLARE @DataDe  VARCHAR(8) = '20261101';   -- emissão inicial da fatura (AAAAMMDD)
DECLARE @DataAte VARCHAR(8) = '20261130';   -- emissão final da fatura   (AAAAMMDD)
DECLARE @TipoFat VARCHAR(3) = 'FT';         -- tipo de título da fatura
DECLARE @PrefSap VARCHAR(3) = 'SAP';        -- conteúdo do MV_XAPRPRF

/*---------------------- RECEBER ----------------------*/
SELECT [TYPE]      = 'REC',
       FILIAL      = SE1.E1_FILIAL,
       PREFIXO     = SE1.E1_PREFIXO,
       NUM         = SE1.E1_NUM,
       PARCELA     = SE1.E1_PARCELA,
       TIPO        = SE1.E1_TIPO,
       CODCLI      = SE1.E1_CLIENTE,
       ZZLOJC      = SE1.E1_LOJA,
       CODFOR      = '',
       ZZLOJF      = '',
       DOCDATE     = SE1.E1_EMISSAO,
       DUEDATE     = SE1.E1_VENCREA,
       VALOR       = SE1.E1_VALOR,
       CTE_DOC     = DT6.DT6_DOC,
       CTE_SERIE   = DT6.DT6_SERIE,
       CTE_CHAVE   = DT6.DT6_CHVCTE,
       CTE_EMISSAO = DT6.DT6_DATEMI,
       CTE_VALOR   = DT6.DT6_VALFAT,
       KNDNR       = DT6.DT6_CLIDEV,
       WWVDR       = '',
       WWPOD       = DT6.DT6_CDRORI,
       WWPOA       = DT6.DT6_CDRDES
  FROM SE1010 SE1
 INNER JOIN DT6010 DT6
         ON DT6.DT6_FILDEB = SE1.E1_FILIAL
        AND DT6.DT6_PREFIX = SE1.E1_PREFIXO
        AND DT6.DT6_NUM    = SE1.E1_NUM
        AND DT6.DT6_TIPO   = SE1.E1_TIPO
        AND DT6.DT6_CLIDEV = SE1.E1_CLIENTE
        AND DT6.DT6_LOJDEV = SE1.E1_LOJA
        AND DT6.D_E_L_E_T_ = ' '
 WHERE SE1.E1_TIPO    = @TipoFat
   AND SE1.E1_EMISSAO BETWEEN @DataDe AND @DataAte
   AND SE1.E1_SALDO   > 0             -- só fatura em aberto
   AND SE1.E1_PREFIXO <> @PrefSap     -- fatura que veio do SAP não volta
   AND SE1.D_E_L_E_T_ = ' '

UNION ALL

/*----------------------- PAGAR -----------------------*/
SELECT [TYPE]      = 'PAY',
       FILIAL      = FAT.E2_FILIAL,
       PREFIXO     = FAT.E2_PREFIXO,
       NUM         = FAT.E2_NUM,
       PARCELA     = FAT.E2_PARCELA,
       TIPO        = FAT.E2_TIPO,
       CODCLI      = '',
       ZZLOJC      = '',
       CODFOR      = FAT.E2_FORNECE,
       ZZLOJF      = FAT.E2_LOJA,
       DOCDATE     = FAT.E2_EMISSAO,
       DUEDATE     = FAT.E2_VENCREA,
       VALOR       = TIT.E2_VALOR,
       CTE_DOC     = SF1.F1_DOC,
       CTE_SERIE   = SF1.F1_SERIE,
       CTE_CHAVE   = SF1.F1_CHVNFE,
       CTE_EMISSAO = SF1.F1_EMISSAO,
       CTE_VALOR   = SF1.F1_VALBRUT,
       KNDNR       = DT6.DT6_CLIDEV,
       WWVDR       = TIT.E2_FORNECE,
       WWPOD       = DT6.DT6_CDRORI,
       WWPOA       = DT6.DT6_CDRDES
  FROM SE2010 FAT
 INNER JOIN SE2010 TIT
         ON TIT.E2_FILIAL  = FAT.E2_FILIAL
        AND TIT.E2_FATURA  = FAT.E2_NUM
        AND TIT.E2_FATPREF = FAT.E2_PREFIXO
        AND TIT.E2_FORNECE = FAT.E2_FORNECE
        AND TIT.E2_LOJA    = FAT.E2_LOJA
        AND TIT.D_E_L_E_T_ = ' '
  LEFT JOIN SF1010 SF1
         ON SF1.F1_FILIAL  = TIT.E2_FILIAL
        AND SF1.F1_DOC     = TIT.E2_NUM
        AND SF1.F1_SERIE   = TIT.E2_PREFIXO
        AND SF1.F1_FORNECE = TIT.E2_FORNECE
        AND SF1.F1_LOJA    = TIT.E2_LOJA
        AND SF1.D_E_L_E_T_ = ' '
  LEFT JOIN CKO010 CKO
         ON CKO.CKO_CHVDOC = SF1.F1_CHVNFE
        AND CKO.CKO_CODEDI = '214'
        AND CKO.D_E_L_E_T_ = ' '
 OUTER APPLY (SELECT CAST(CKO.CKO_XMLRET AS VARCHAR(MAX)) AS XML_TXT) T
 OUTER APPLY (SELECT CHARINDEX('<chCTe>', T.XML_TXT,
                               NULLIF(CHARINDEX('<docAnt>', T.XML_TXT), 0)) AS POS) P
 OUTER APPLY (SELECT CASE WHEN P.POS > 0
                          THEN SUBSTRING(T.XML_TXT, P.POS + 7, 44)
                     END AS CHV_CTE_GLOVIS) X
  LEFT JOIN DT6010 DT6
         ON DT6.DT6_FILIAL = ' '
        AND DT6.DT6_DOC    = SUBSTRING(X.CHV_CTE_GLOVIS, 26, 9)
        AND DT6.DT6_SERIE  = SUBSTRING(X.CHV_CTE_GLOVIS, 23, 3)
        AND DT6.DT6_CHVCTE = X.CHV_CTE_GLOVIS
        AND DT6.D_E_L_E_T_ = ' '
 WHERE FAT.E2_TIPO    = @TipoFat
   AND FAT.E2_EMISSAO BETWEEN @DataDe AND @DataAte
   AND FAT.E2_SALDO   > 0             -- só fatura em aberto
   AND FAT.E2_PREFIXO <> @PrefSap     -- fatura que veio do SAP não volta
   AND FAT.D_E_L_E_T_ = ' '

 ORDER BY [TYPE], NUM, CTE_DOC
