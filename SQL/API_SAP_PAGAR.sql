/*==========================================================
API SAP - Posted Docs - PAGAR (SE2)

Regras:
  - Só saldo real (CT2_TPSALD = '1')
  - Só título em aberto (E2_SALDO > 0)
  - Título que veio do SAP (prefixo MV_XAPRPRF) não volta
  - Fatura (tipo FT) não entra: vai na query de faturas
  - Lançamento de partida dobrada vira duas linhas:
      DC = '1' -> débito / DC = '2' -> crédito
  - Documento (IFNUM) já enviado com sucesso (ZZJ status 1) não vai de novo
  - Inclusão de título a pagar (CV3 -> SE2)
  - Baixa de título a pagar    (CV3 -> SE5 com E5_RECPAG = 'P' -> SE2)  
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
      AND CV3.CV3_TABORI IN ('SE2', 'SE5')
      AND LTRIM(RTRIM(CV3.CV3_RECDES)) <> ''
),
TITULOS AS (
    -- Inclusão de título a pagar
    SELECT R.CT2REC, SE2REC = R.RECORI
    FROM RASTRO R
    WHERE R.TABORI = 'SE2'

    UNION ALL
    -- Baixas a pagar (contabilizadas pela SE5)
    SELECT R.CT2REC, SE2.R_E_C_N_O_
    FROM RASTRO R
    INNER JOIN SE5010 SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' '
    INNER JOIN SE2010 SE2 ON SE2.D_E_L_E_T_ = ' '
           AND SE2.E2_FILIAL  = SE5.E5_FILIAL
           AND SE2.E2_PREFIXO = SE5.E5_PREFIXO
           AND SE2.E2_NUM     = SE5.E5_NUMERO
           AND SE2.E2_PARCELA = SE5.E5_PARCELA
           AND SE2.E2_TIPO    = SE5.E5_TIPO
           AND SE2.E2_FORNECE = SE5.E5_CLIFOR
           AND SE2.E2_LOJA    = SE5.E5_LOJA
    WHERE R.TABORI = 'SE5'
      AND SE5.E5_RECPAG = 'P'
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
        TIPO      = 'PAY',
        VALOR     = CAST(CT2.CT2_VALOR AS DECIMAL(16,2)),
        DEBITO    = CASE LADO.DC WHEN '1' THEN LADO.CONTA ELSE '' END,
        CREDIT    = CASE LADO.DC WHEN '2' THEN LADO.CONTA ELSE '' END,
        CCUSTO    = LADO.CCUSTO,
        HIST      = LTRIM(RTRIM(CT2.CT2_HIST)),
        MOEDA     = CASE CT2.CT2_MOEDLC WHEN '01' THEN 'BRL' ELSE CT2.CT2_MOEDLC END,
        CODBAR    = ISNULL(LTRIM(RTRIM(SE2.E2_CODBAR)), ''),
        CODCLI    = '',
        ZZLOJC    = '',
        CODFOR    = SE2.E2_FORNECE,
        ZZLOJF    = SE2.E2_LOJA,
        DUEDATE   = ISNULL(LTRIM(RTRIM(SE2.E2_BAIXA)), ''),
        DOCDATE   = ISNULL(LTRIM(RTRIM(SE2.E2_EMISSAO)), ''),
        XFLUIGNUM = '',   -- no pagar não tem número Fluig (igual ao GLHSAP02)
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
    INNER JOIN SE2010 SE2 ON SE2.R_E_C_N_O_ = T.SE2REC AND SE2.D_E_L_E_T_ = ' '
    WHERE CT2.CT2_DATA BETWEEN @DataDe AND @DataAte
      AND LADO.CONTA <> ''              -- descarta o lado sem conta
      AND SE2.E2_SALDO > 0              -- só título em aberto
      AND SE2.E2_PREFIXO <> @PrefSap    -- título que veio do SAP não volta
      AND SE2.E2_TIPO    <> @TipoFat    -- fatura vai na query de faturas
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
