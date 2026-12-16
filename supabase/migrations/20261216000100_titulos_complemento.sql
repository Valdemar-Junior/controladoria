-- Complemento do título (titulos.complemento no ERP), para o relatório de previsão da semana.
-- Depois de rodar, a consulta do n8n precisa trazer t.complemento (n8n/consulta-titulos-erp.sql).
-- Pode ser rodada de novo sem problema.

alter table public.titulos_pagar add column if not exists complemento text;

-- sincronizar_titulos passa a gravar o complemento (o resto é igual)
create or replace function public.sincronizar_titulos(p_desde date, p_titulos jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sync      bigint;
  v_linhas    int;
  v_removidos int;
  v_novos     int;
begin
  if p_desde is null then
    raise exception 'p_desde é obrigatório';
  end if;
  if p_titulos is null or jsonb_typeof(p_titulos) <> 'array' or jsonb_array_length(p_titulos) = 0 then
    raise exception 'p_titulos veio vazio; nada foi alterado';
  end if;

  insert into sincronizacoes (desde) values (p_desde) returning id into v_sync;

  create temp table _recebidos on commit drop as
  select *
  from jsonb_to_recordset(p_titulos) as x(
    id integer, empresa_id integer, filial_id integer, tipo_titulo_id integer,
    fornecedor_id integer, fornecedor_nome text, historico_id integer, historico_erp text, numero_titulo bigint,
    data_emissao date, data_vencimento date, data_ultimo_pagamento date, data_cancelamento date,
    valor_nominal numeric, valor_pago numeric, valor_pendente numeric,
    observacao text, complemento text, erp_updated_at timestamp
  );

  if exists (select 1 from _recebidos where id is null or data_vencimento is null) then
    raise exception 'há título sem id ou sem data_vencimento';
  end if;

  insert into de_para_historicos (historico_id, historico_erp, situacao)
  select distinct on (historico_id)
         historico_id,
         coalesce(nullif(trim(historico_erp), ''), 'Histórico ' || historico_id),
         'pendente'
  from _recebidos
  where historico_id is not null
  order by historico_id
  on conflict (historico_id) do nothing;
  get diagnostics v_novos = row_count;

  insert into titulos_pagar (
    id, empresa_id, filial_id, tipo_titulo_id, fornecedor_id, fornecedor_nome, historico_id, numero_titulo,
    data_emissao, data_vencimento, data_ultimo_pagamento, data_cancelamento,
    valor_nominal, valor_pago, valor_pendente, observacao, complemento, erp_updated_at, sincronizado_em
  )
  select id, empresa_id, filial_id, tipo_titulo_id, fornecedor_id, nullif(trim(fornecedor_nome), ''), historico_id, numero_titulo,
         data_emissao, data_vencimento, data_ultimo_pagamento, data_cancelamento,
         coalesce(valor_nominal, 0), coalesce(valor_pago, 0), coalesce(valor_pendente, 0),
         observacao, nullif(trim(complemento), ''), erp_updated_at, now()
  from _recebidos
  on conflict (id) do update set
    empresa_id            = excluded.empresa_id,
    filial_id             = excluded.filial_id,
    tipo_titulo_id        = excluded.tipo_titulo_id,
    fornecedor_id         = excluded.fornecedor_id,
    fornecedor_nome       = excluded.fornecedor_nome,
    historico_id          = excluded.historico_id,
    numero_titulo         = excluded.numero_titulo,
    data_emissao          = excluded.data_emissao,
    data_vencimento       = excluded.data_vencimento,
    data_ultimo_pagamento = excluded.data_ultimo_pagamento,
    data_cancelamento     = excluded.data_cancelamento,
    valor_nominal         = excluded.valor_nominal,
    valor_pago            = excluded.valor_pago,
    valor_pendente        = excluded.valor_pendente,
    observacao            = excluded.observacao,
    complemento           = excluded.complemento,
    erp_updated_at        = excluded.erp_updated_at,
    sincronizado_em       = excluded.sincronizado_em;
  get diagnostics v_linhas = row_count;

  delete from titulos_pagar t
  where t.data_vencimento >= p_desde
    and not exists (select 1 from _recebidos r where r.id = t.id);
  get diagnostics v_removidos = row_count;

  update sincronizacoes set finalizado_em = now(), linhas = v_linhas where id = v_sync;

  return jsonb_build_object('sincronizacao', v_sync, 'titulos', v_linhas, 'removidos', v_removidos, 'historicos_novos', v_novos);
end
$$;

revoke all on function public.sincronizar_titulos(date, jsonb) from public, anon, authenticated;
grant execute on function public.sincronizar_titulos(date, jsonb) to service_role;
