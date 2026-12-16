-- Corrige 2 vencidos que entraram na foto de 12/12 pelo script de reconstrução com o valor de HOJE
-- (foram alterados no ERP em 14/12). Valores do sábado conforme o Relatório Contas a Pagar de 12/12 11h39.
-- Depois disso, a semana de 14/12 bate com o relatório: 263 títulos, R$ 1.049.837,60.

update public.foto_itens i
   set valor_pendente = v.pendente, valor_nominal = v.pendente, valor_pago = 0
  from public.fotos f,
       (values ('131120261041'::text, 1280.19), ('81220261449', 223.33)) as v(numero, pendente)
 where f.id = i.foto_id
   and f.semana_inicio = '2026-12-14'
   and i.atrasado
   and i.numero_titulo::text = v.numero;

select i.numero_titulo, i.fornecedor_nome, i.valor_nominal, i.valor_pendente
  from public.foto_itens i join public.fotos f on f.id = i.foto_id
 where f.semana_inicio = '2026-12-14' and i.numero_titulo::text in ('131120261041', '81220261449');
