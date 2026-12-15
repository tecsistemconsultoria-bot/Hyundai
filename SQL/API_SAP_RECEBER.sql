/*==========================================================
API SAP - Posted Docs - RECEBER (SE1)

Regras:
  - Só saldo real (CT2_TPSALD = '1')
  - Só título em aberto (E1_SALDO > 0)
  - Título que veio do SAP (prefixo MV_XAPRPRF) não volta
  - Fatura (tipo FT) não entra: vai na query de faturas
  - Lançamento de partida dobrada vira duas linhas:
    DC = '1' -> débito / DC = '2' -> crédito
  - Documento (IFNUM) já enviado com sucesso (ZZJ status 1) não vai de novo
  - Inclusão de título a receber (CV3 -> SE1)
  - Baixa de título a receber    (CV3 -> SE5 com E5_RECPAG = 'R' -> SE1)
Ajuste o sufixo de empresa (010) conforme o seu ambiente
=============================================================*/

DECLARE @DataDe    VARCHAR(8) = '20261101';   -- CT2_DATA inicial (AAAAMMDD)
DECLARE @DataAte   VARCHAR(8) = '20261130';   -- CT2_DATA final   (AAAAMMDD)
DECLARE @PrefSap   VARCHAR(3) = 'SAP';        -- conteúdo do MV_XAPRPRF
DECLARE @TipoFat   VARCHAR(3) = 'FT';         -- tipo de título da fatura (fica de fora)
DECLARE @FilialZZJ VARCHAR(8) = '';           -- xFilial("ZZJ") (em branco se a ZZJ for compartilhada)

WITH RASTRO AS (
    -- Ligação lançamento contábil (CT2) x origem
    SELECT
        CT2REC = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECDES)) AS INT),
        TABORI = CV3.CV3_TABORI,
        RECORI = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECORI)) AS INT)
    FROM CV3010 CV3
    WHERE CV3.D_E_L_E_T_ = ' '
      AND CV3.CV3_TABORI IN ('SE1', 'SE5')
      AND LTRIM(RTRIM(CV3.CV3_RECDES)) <> ''
),
TITULOS AS (
    -- Inclusão de título a receber
    SELECT R.CT2REC, SE1REC = R.RECORI
    FROM RASTRO R
    WHERE R.TABORI = 'SE1'

    UNION ALL
    -- Baixas a receber (contabilizadas pela SE5)
    SELECT R.CT2REC, SE1.R_E_C_N_O_
    FROM RASTRO R
    INNER JOIN SE5010 SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' '
    INNER JOIN SE1010 SE1 ON SE1.D_E_L_E_T_ = ' '
           AND SE1.E1_FILIAL  = SE5.E5_FILIAL
           AND SE1.E1_PREFIXO = SE5.E5_PREFIXO
           AND SE1.E1_NUM     = SE5.E5_NUMERO
           AND SE1.E1_PARCELA = SE5.E5_PARCELA
           AND SE1.E1_TIPO    = SE5.E5_TIPO
           AND SE1.E1_CLIENTE = SE5.E5_CLIFOR
           AND SE1.E1_LOJA    = SE5.E5_LOJA
    WHERE R.TABORI = 'SE5'
      AND SE5.E5_RECPAG = 'R'
),
BASE AS (
    -- Linhas distintas (débito / crédito)
    SELECT DISTINCT
        IFNUM     = 'TOT' + CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC,
        FILIAL    = CT2.CT2_FILIAL,
        DATALC    = CT2.CT2_DATA,
        LOTE      = CT2.CT2_LOTE,
        SBLOTE    = CT2.CT2_SBLOTE,
        DOC       = CT2.CT2_DOC,
        ITEM      = CT2.CT2_LINHA,
        DC        = LADO.DC,
        TIPO      = 'REC',
        VALOR     = CAST(CT2.CT2_VALOR AS DECIMAL(16,2)),
        DEBITO    = CASE LADO.DC WHEN '1' THEN LADO.CONTA ELSE '' END,
        CREDIT    = CASE LADO.DC WHEN '2' THEN LADO.CONTA ELSE '' END,
        CCUSTO    = LADO.CCUSTO,
        HIST      = LTRIM(RTRIM(CT2.CT2_HIST)),
        MOEDA     = CASE CT2.CT2_MOEDLC WHEN '01' THEN 'BRL' ELSE CT2.CT2_MOEDLC END,
        CODBAR    = ISNULL(LTRIM(RTRIM(SE1.E1_CODBAR)), ''),
        CODCLI    = SE1.E1_CLIENTE,
        ZZLOJC    = SE1.E1_LOJA,
        CODFOR    = '',
        ZZLOJF    = '',
        DUEDATE   = ISNULL(LTRIM(RTRIM(SE1.E1_BAIXA)), ''),
        DOCDATE   = ISNULL(LTRIM(RTRIM(SE1.E1_EMISSAO)), ''),
        XFLUIGNUM = ISNULL(LTRIM(RTRIM(SE1.E1_ZZFLUIG)), ''),
        -- Sem LTRIM: a chave começa pela filial, que pode ser em branco
        CT2KEY    = RTRIM(CT2.CT2_KEY),
        RECCT2    = CT2.R_E_C_N_O_
    FROM TITULOS T
    INNER JOIN CT2010 CT2 ON CT2.R_E_C_N_O_ = T.CT2REC
           AND CT2.D_E_L_E_T_ = ' '
           AND CT2.CT2_TPSALD = '1'   -- saldo real
    CROSS APPLY (
        VALUES
            ('1', LTRIM(RTRIM(CT2.CT2_DEBITO)), LTRIM(RTRIM(CT2.CT2_CCD))),
            ('2', LTRIM(RTRIM(CT2.CT2_CREDIT)), LTRIM(RTRIM(CT2.CT2_CCC)))
    ) AS LADO (DC, CONTA, CCUSTO)
    INNER JOIN SE1010 SE1 ON SE1.R_E_C_N_O_ = T.SE1REC AND SE1.D_E_L_E_T_ = ' '
    WHERE CT2.CT2_DATA BETWEEN @DataDe AND @DataAte
      AND LADO.CONTA <> ''              -- descarta o lado sem conta
      AND SE1.E1_SALDO > 0              -- só título em aberto
      AND SE1.E1_PREFIXO <> @PrefSap    -- título que veio do SAP não volta
      AND SE1.E1_TIPO    <> @TipoFat    -- fatura vai na query de faturas
)
SELECT
    B.IFNUM,
    IFITM     = RIGHT('000' + CAST(ROW_NUMBER() OVER (PARTITION BY B.IFNUM ORDER BY B.ITEM, B.DC) AS VARCHAR(3)), 3),
    B.FILIAL,
    [DATA]    = B.DATALC,
    B.LOTE, B.SBLOTE, B.DOC, B.ITEM, B.DC,
    [TYPE]    = B.TIPO,
    VALOR     = CONVERT(VARCHAR(30), B.VALOR),
    B.DEBITO, B.CREDIT, B.CCUSTO, B.HIST, B.MOEDA, B.CODBAR, B.CODCLI, B.ZZLOJC, B.CODFOR, B.ZZLOJF,
    B.DUEDATE, B.DOCDATE, B.XFLUIGNUM,
    CT2_KEY   = B.CT2KEY,
    RECCT2    = CONVERT(VARCHAR(20), B.RECCT2)
FROM BASE B
-- Documento já enviado com sucesso (ZZJ status 1) não vai de novo
WHERE NOT EXISTS (
    SELECT 1 FROM ZZJ010 ZZJ
    WHERE ZZJ.ZZJ_FILIAL = @FilialZZJ
      AND ZZJ.ZZJ_IFNUM  = B.IFNUM
      AND ZZJ.ZZJ_STATUS = '1'
      AND ZZJ.D_E_L_E_T_ = ' '
)
ORDER BY B.IFNUM, IFITM
