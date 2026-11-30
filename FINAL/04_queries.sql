-- =====================================================================
-- 04_queries.sql — SQL-запити екранів ІС «Медичний центр»
-- СУБД: MySQL 8.0. Порядок запуску: 01_schema → 02_seed → 03_objects → 04_queries
-- (функції fn_short_name, fn_money і представлення v_* створює 03_objects.sql).
--
-- Номер запиту Qx.y містить номер екрана x (таблиця 2.3).
-- Спершу йдуть запити, що лише читають дані (Е1, список Е2), — тому їхні результати
-- не залежать від змін, які роблять кнопки «Додати», «Редагувати», «Скасувати» нижче.
-- Усі запити, що залежать від поточної дати, використовують змінну @today,
-- тож результат відтворюється в будь-який день (а не лише 24.11.2026).
-- =====================================================================

USE medical_centre;

-- Дата «сьогодні» для всіх запитів скрипта: тестові дані «живуть» навколо 24.11.2026.
-- У застосунку сюди підставляється CURDATE().
SET @today = '2026-11-24';


-- =====================================================================
-- Е1. Головна (дашборд)
-- =====================================================================

-- Q1.1. Чотири лічильники
SELECT
    (SELECT COUNT(*) FROM v_patients_list WHERE is_active = TRUE) AS `Пацієнтів (активних)`,
    (SELECT COUNT(*) FROM v_appointments_full
      WHERE DATE(starts_at) = @today AND status <> 'Відмінено') AS `Записів на сьогодні`,
    (SELECT fn_money(IFNULL(SUM(amount), 0)) FROM transactions
      WHERE transaction_type = 'Дохід'
        AND transaction_date BETWEEN DATE_FORMAT(@today, '%Y-%m-01') AND LAST_DAY(@today)) AS `Надходження за місяць`,
    (SELECT COUNT(*) FROM v_device_license
      WHERE license_expires_on BETWEEN @today AND DATE_ADD(@today, INTERVAL 30 DAY)) AS `Ліцензії спливають (≤30 дн.)`;

-- Q1.2. Записи на сьогодні
SELECT DATE_FORMAT(starts_at, '%H:%i') AS `Час`,
       patient_name                    AS `Пацієнт`,
       doctor_name                     AS `Лікар`,
       status                          AS `Статус`
FROM v_appointments_full
WHERE DATE(starts_at) = @today AND status <> 'Відмінено'
ORDER BY starts_at;

-- Q1.3. ТОП-5 лікарів за поточний місяць (кількість проведених прийомів і виручка)
-- RANK() — віконна функція: однакова кількість прийомів дає однакове місце (1, 1, 1, 1, 5)
SELECT RANK() OVER (ORDER BY COUNT(*) DESC) AS `Місце`,
       doctor_name                          AS `Лікар`,
       COUNT(*)                             AS `Прийомів`,
       fn_money(SUM(total_price))           AS `Виручка`
FROM v_appointments_full
WHERE status = 'Закінчено'
  AND starts_at >= DATE_FORMAT(@today, '%Y-%m-01')
  AND starts_at <  DATE_ADD(LAST_DAY(@today), INTERVAL 1 DAY)
GROUP BY worker_id, doctor_name
ORDER BY `Прийомів` DESC, SUM(total_price) DESC
LIMIT 5;

-- Q1.4. Останні 5 транзакцій
SELECT DATE_FORMAT(transaction_date, '%d.%m.%Y') AS `Дата`,
       transaction_type                          AS `Тип`,
       fn_money(amount)                          AS `Сума`,
       purpose                                   AS `Призначення`
FROM transactions
ORDER BY transaction_date DESC, id DESC
LIMIT 5;

-- Q1.5. Попередження: партії з терміном ≤30 днів, ліцензії ≤30 днів, несправна техніка
SELECT 'Склад' AS `Розділ`,
       CONCAT('Партія №', sb.id, ' «', c.name, '» — ',
              IF(sb.expiration_date < @today, 'прострочена з ', 'придатна до '),
              DATE_FORMAT(sb.expiration_date, '%d.%m.%Y')) AS `Попередження`
FROM stock_batches sb
JOIN consumables c ON c.id = sb.consumable_id
WHERE sb.remaining_quantity > 0
  AND sb.expiration_date <= DATE_ADD(@today, INTERVAL 30 DAY)
UNION ALL
SELECT 'Техніка',
       CONCAT('Ліцензія «', name, '» ',
              IF(license_expires_on < @today, 'прострочена з ', 'спливає '),
              DATE_FORMAT(license_expires_on, '%d.%m.%Y'))
FROM v_device_license
WHERE license_expires_on <= DATE_ADD(@today, INTERVAL 30 DAY)
UNION ALL
SELECT 'Техніка', CONCAT('«', name, '» — статус «', status, '»')
FROM v_device_license
WHERE status <> 'Працює';


-- =====================================================================
-- Е2. Пацієнти (каталог)
-- =====================================================================
-- Фільтри: NULL — фільтр не застосовано. Вік задається діапазоном «від … до …».
SET @search = NULL, @family_doctor = NULL, @type = NULL, @activeness = TRUE, @gender = NULL,
    @age_from = NULL, @age_to = NULL;

-- Q2.1. Список пацієнтів з пошуком, фільтрами й пагінацією
SELECT id                                  AS `№`,
       full_name                           AS `ПІБ`,
       phone                               AS `Телефон`,
       DATE_FORMAT(birth_date, '%d.%m.%Y') AS `Дата народж.`,
       LEFT(gender, 1)                     AS `Стать`,
       patient_type                        AS `Тип`,
       IFNULL(family_doctor, '-')          AS `Сімейний лікар`,
       IF(is_active, 'Активний', 'Архів')  AS `Статус`
FROM v_patients_list
WHERE is_active = @activeness                                                      -- за статусом
  AND (@type IS NULL OR patient_type_id = @type)                                   -- за типом
  AND (@search IS NULL OR full_name LIKE CONCAT('%', @search, '%'))                -- за ПІБ
  AND (@family_doctor IS NULL OR family_doctor_id = @family_doctor)                -- за сімейним лікарем
  AND (@age_from IS NULL OR TIMESTAMPDIFF(YEAR, birth_date, @today) >= @age_from)  -- вік від
  AND (@age_to   IS NULL OR TIMESTAMPDIFF(YEAR, birth_date, @today) <= @age_to)    -- вік до
  AND (@gender IS NULL OR gender = @gender)                                        -- за статтю
ORDER BY id
LIMIT 14 OFFSET 0;

-- Q2.2. Кількість пацієнтів для пагінації («показано 1–14 з N»)
SELECT COUNT(*) AS `Усього`
FROM v_patients_list
WHERE is_active = @activeness
  AND (@type IS NULL OR patient_type_id = @type)
  AND (@search IS NULL OR full_name LIKE CONCAT('%', @search, '%'))
  AND (@family_doctor IS NULL OR family_doctor_id = @family_doctor)
  AND (@age_from IS NULL OR TIMESTAMPDIFF(YEAR, birth_date, @today) >= @age_from)
  AND (@age_to   IS NULL OR TIMESTAMPDIFF(YEAR, birth_date, @today) <= @age_to)
  AND (@gender IS NULL OR gender = @gender);

-- Е2. Дії з кнопок (форми «Додати пацієнта», «Редагувати пацієнта», діалог деактивації)

-- Q2.3. Додати пацієнта (форма «Додати пацієнта»)
SET @last_name = 'Мирошниченко', @first_name = 'Іван', @middle_name = 'Петрович',   -- по батькові може бути NULL
    @phone = '+380671112233', @birth_date = '1989-04-17', @gender = 'Чоловік',
    @patient_type = 1, @family_doctor = 4,    -- 1 = Дорослий, 4 = Шевченко А. М. (може бути NULL)
    @contract = NULL;                         -- договір — лише для корпоративного клієнта (БП-15)

INSERT INTO patients (last_name, first_name, middle_name, phone, birth_date, gender,
                      patient_type_id, family_doctor_id, contract_id)
VALUES (@last_name, @first_name, @middle_name, @phone, @birth_date, @gender,
        @patient_type, @family_doctor, @contract);

SELECT LAST_INSERT_ID() AS `Id нового пацієнта`;   -- id, який отримав новий запис

-- Q2.4. Редагувати пацієнта (форма «Редагувати пацієнта», № 11 — Тимошенко Л. В.)
-- Спершу форма підтягує поточні значення обраного пацієнта:
SET @id = 11;

SELECT last_name, first_name, middle_name, phone, DATE_FORMAT(birth_date, '%d.%m.%Y') AS birth_date,
       gender, patient_type_id, family_doctor_id, contract_id, is_active
FROM patients
WHERE id = @id;

-- Після натискання «Зберегти» оновлюються всі поля форми:
SET @last_name = 'Тимошенко', @first_name = 'Людмила', @middle_name = 'Василівна',
    @phone = '+380502229911', @birth_date = '1960-10-08', @gender = 'Жінка',
    @patient_type = 3, @family_doctor = 4, @contract = NULL;    -- змінено номер телефону

UPDATE patients
SET last_name        = @last_name,
    first_name       = @first_name,
    middle_name      = @middle_name,
    phone            = @phone,
    birth_date       = @birth_date,
    gender           = @gender,
    patient_type_id  = @patient_type,
    family_doctor_id = @family_doctor,
    contract_id      = @contract
WHERE id = @id;

-- Кнопка «Деактивувати» відкриває діалог екрана Е6 (№ 8 — Король А. В.):
-- деактивація разом зі скасуванням майбутніх записів виконується запитами Q6.1–Q6.2.


-- =====================================================================
-- Е3. Картка пацієнта
-- =====================================================================
SET @id = 11;

-- Q3.1. Шапка картки пацієнта
SELECT full_name                                    AS `Пацієнт`,
       CONCAT(TIMESTAMPDIFF(YEAR, birth_date, @today),
              ' (', DATE_FORMAT(birth_date, '%d.%m.%Y'), ')') AS `Вік`,
       CONCAT(gender, ' · ', patient_type)          AS `Стать і тип`,
       phone                                        AS `Телефон`,
       IFNULL(family_doctor, '-')                   AS `Сімейний лікар`
FROM v_patients_list
WHERE id = @id;

-- Q3.2. Медичні записи пацієнта (таблиця в центрі картки)
-- GROUP BY + GROUP_CONCAT(DISTINCT ...): один рядок на медзапис, навіть якщо в нього
-- кілька послуг, діагнозів чи аналізів (без групування рядки «розмножуються»)
SELECT mr.id                                              AS `№`,
       DATE_FORMAT(mr.record_date, '%d.%m.%Y')            AS `Дата`,
       CONCAT('№', a.id, ' - ', GROUP_CONCAT(DISTINCT s.name SEPARATOR ', ')) AS `Прийом`,
       fn_short_name(w.last_name, w.first_name, w.middle_name) AS `Лікар`,
       GROUP_CONCAT(DISTINCT d.icd_code SEPARATOR ', ')   AS `Код`,
       IFNULL(GROUP_CONCAT(DISTINCT tt.name SEPARATOR ', '), '-') AS `Лікування`,
       IFNULL(GROUP_CONCAT(DISTINCT an.name SEPARATOR ', '), '-') AS `Аналізи`,
       IFNULL(CONCAT(DATE_FORMAT(s_l.start_date, '%d.%m'), '-', DATE_FORMAT(s_l.end_date, '%d.%m')), '-') AS `Лікарняний`
FROM medical_records mr
JOIN appointments a ON mr.appointment_id = a.id
JOIN workers w ON a.worker_id = w.id
LEFT JOIN appointment_services a_s ON a_s.appointment_id = a.id
LEFT JOIN worker_services w_s ON a_s.worker_service_id = w_s.id
LEFT JOIN services s ON w_s.service_id = s.id
LEFT JOIN medical_record_diagnoses m_d ON m_d.medical_record_id = mr.id
LEFT JOIN diagnoses d ON m_d.diagnosis_id = d.id
LEFT JOIN medical_record_treatments m_t ON m_t.medical_record_id = mr.id
LEFT JOIN treatment_types tt ON m_t.treatment_type_id = tt.id
LEFT JOIN medical_record_analyses m_a ON m_a.medical_record_id = mr.id
LEFT JOIN analyses an ON m_a.analysis_id = an.id
LEFT JOIN sick_leaves s_l ON s_l.medical_record_id = mr.id
WHERE a.patient_id = @id
GROUP BY mr.id, mr.record_date, a.id, w.last_name, w.first_name, w.middle_name, s_l.start_date, s_l.end_date
ORDER BY mr.record_date;

-- Q3.3. Деталі обраного медичного запису (права панель картки)
SET @record = 5;

-- аналізи з лабораторією та результатом
SELECT an.name                          AS `Аналіз`,
       IFNULL(cp.name, 'у центрі')      AS `Лабораторія`,
       IFNULL(mra.result, 'очікується') AS `Результат`
FROM medical_record_analyses mra
JOIN analyses an ON an.id = mra.analysis_id
LEFT JOIN counterparties cp ON cp.id = an.counterparty_id
WHERE mra.medical_record_id = @record;

-- діагнози: код і назва зберігаються в окремих стовпцях (1НФ)
SELECT d.icd_code AS `Код`,
       d.name     AS `Діагноз`
FROM medical_record_diagnoses mrd
JOIN diagnoses d ON d.id = mrd.diagnosis_id
WHERE mrd.medical_record_id = @record;

-- лікарняний
SELECT CONCAT('з ', DATE_FORMAT(start_date, '%d.%m.%Y'), ' по ', DATE_FORMAT(end_date, '%d.%m.%Y')) AS `Лікарняний`,
       DATEDIFF(end_date, start_date) + 1 AS `Днів`
FROM sick_leaves
WHERE medical_record_id = @record;

-- лікування
SELECT tt.name AS `Вид лікування`, IFNULL(mrt.description, '—') AS `Призначення`
FROM medical_record_treatments mrt
JOIN treatment_types tt ON tt.id = mrt.treatment_type_id
WHERE mrt.medical_record_id = @record;


-- =====================================================================
-- Е4. Додати медичний запис
-- =====================================================================

-- Q4.1. Список «Прийом» у формі: прийоми лікаря до сьогодні включно, для яких ще немає медзапису
SET @doctor = 8;   -- Поліщук В. І.

SELECT id                                        AS `№ прийому`,
       DATE_FORMAT(starts_at, '%d.%m.%Y %H:%i')  AS `Дата і час`,
       patient_name                              AS `Пацієнт`,
       status                                    AS `Статус`
FROM v_appointments_full
WHERE worker_id = @doctor
  AND status IN ('Заплановано', 'Закінчено')
  AND medical_record_id IS NULL                 -- медзапису ще немає
  AND DATE(starts_at) <= @today
ORDER BY starts_at DESC;

-- Q4.2. Збереження медичного запису — кілька таблиць в одній транзакції
-- Приклад: прийом №56 (Захарченко І. П. у стоматолога Поліщука В. І., лікування карієсу)
SET @appointment = 56,
    @diagnosis   = 5,            -- K02.1 Карієс дентину
    @treatment   = 6,            -- Стоматологічне лікування
    @treat_text  = 'Пломбування, 1 відвідування',
    @analysis    = NULL,         -- аналізи не призначено
    @sick_start  = NULL,         -- лікарняний не видається
    @sick_end    = NULL;

START TRANSACTION;

INSERT INTO medical_records (appointment_id, record_date)
SELECT id, DATE(starts_at) FROM appointments WHERE id = @appointment;

SET @record = LAST_INSERT_ID();

INSERT INTO medical_record_diagnoses (medical_record_id, diagnosis_id)
VALUES (@record, @diagnosis);

-- рядки нижче додаються лише тоді, коли поле у формі заповнене
INSERT INTO medical_record_treatments (medical_record_id, treatment_type_id, description)
SELECT @record, @treatment, @treat_text FROM DUAL WHERE @treatment IS NOT NULL;

INSERT INTO medical_record_analyses (medical_record_id, analysis_id, result)
SELECT @record, @analysis, NULL FROM DUAL WHERE @analysis IS NOT NULL;   -- результат внесе медсестра пізніше

INSERT INTO sick_leaves (medical_record_id, start_date, end_date)
SELECT @record, @sick_start, @sick_end FROM DUAL WHERE @sick_start IS NOT NULL;

-- прийом вважається проведеним
UPDATE appointments SET status = 'Закінчено' WHERE id = @appointment;

COMMIT;

-- Q4.3. Значення випадних списків форми (довідники)
SELECT id, CONCAT(icd_code, ' ', name) AS `Діагноз` FROM diagnoses ORDER BY icd_code;
SELECT id, name AS `Вид лікування` FROM treatment_types ORDER BY name;
SELECT an.id, CONCAT(an.name, ' (', IFNULL(cp.name, 'у центрі'), ')') AS `Аналіз`
FROM analyses an LEFT JOIN counterparties cp ON cp.id = an.counterparty_id
ORDER BY an.name;


-- =====================================================================
-- Е5. Редагувати запис на прийом
-- =====================================================================
SET @id = 62;   -- Захарченко І. П., 01.12.2026 14:00

-- Q5.1. Поточні значення для форми
SELECT id                                       AS `№`,
       patient_name                             AS `Пацієнт`,
       doctor_name                              AS `Лікар`,
       services                                 AS `Послуга`,
       DATE_FORMAT(starts_at, '%d.%m.%Y %H:%i') AS `Дата і час`,
       duration_min                             AS `Тривалість, хв`,
       fn_money(total_price)                    AS `Ціна (зафіксована)`,
       status                                   AS `Статус`
FROM v_appointments_full
WHERE id = @id;

-- Q5.2. Перенесення на інший час: перевірка накладок у лікаря й у пацієнта та оновлення
-- в одній транзакції. SELECT … FOR UPDATE блокує записи лікаря й пацієнта до COMMIT,
-- тож інший реєстратор не займе той самий час між перевіркою та UPDATE.
SET @new_start = '2026-12-01 15:00:00';

START TRANSACTION;

SELECT COUNT(*) INTO @conflicts
FROM appointments x
JOIN appointments a ON a.id = @id
WHERE (x.worker_id = a.worker_id OR x.patient_id = a.patient_id)   -- накладка в лікаря або в пацієнта
  AND x.id <> a.id
  AND x.status <> 'Відмінено'
  AND x.starts_at < DATE_ADD(@new_start, INTERVAL a.duration_min MINUTE)
  AND DATE_ADD(x.starts_at, INTERVAL x.duration_min MINUTE) > @new_start
FOR UPDATE;

UPDATE appointments
SET starts_at = @new_start
WHERE id = @id AND @conflicts = 0;          -- якщо час зайнятий, оновиться 0 рядків

SELECT @conflicts AS `Накладок`, ROW_COUNT() AS `Оновлено`;

COMMIT;

-- Q5.3. Зміна статусу: пацієнт не з'явився на прийом №58 (26.11.2026)
SET @id = 58;
UPDATE appointments SET status = 'Не з''явився' WHERE id = @id AND status = 'Заплановано';


-- =====================================================================
-- Е6. Деактивація пацієнта (діалог підтвердження)
-- =====================================================================

-- Q6.1. Що побачить користувач у діалозі: кого деактивують і чого це торкнеться
SET @id = 8;

SELECT CONCAT('№', p.id, ' · ', p.full_name) AS `Пацієнт`,
       (SELECT COUNT(*) FROM appointments a
         WHERE a.patient_id = p.id AND a.status = 'Закінчено') AS `Проведених прийомів (залишаться в історії)`,
       (SELECT COUNT(*) FROM appointments a
         WHERE a.patient_id = p.id AND a.status = 'Заплановано'
           AND a.starts_at >= @today)                          AS `Майбутніх записів (буде скасовано)`
FROM v_patients_list p
WHERE p.id = @id;

-- Q6.2. Деактивація пацієнта разом зі скасуванням його майбутніх записів (одна транзакція)
START TRANSACTION;
UPDATE patients SET is_active = FALSE WHERE id = @id AND is_active = TRUE;
SELECT ROW_COUNT() AS `Деактивовано пацієнтів`;    -- 1 — успішно, 0 — пацієнт уже в архіві
UPDATE appointments SET status = 'Відмінено'
WHERE patient_id = @id AND status = 'Заплановано' AND starts_at >= @today;
SELECT ROW_COUNT() AS `Скасовано записів`;
COMMIT;

-- Q6.3. Звільнення працівника (той самий діалог для працівників) — процедура sp_dismiss_worker:
-- обліковий запис блокується, послуги знімаються з прайсу, майбутні записи скасовуються.
--   CALL sp_dismiss_worker(9, @cancelled); SELECT @cancelled;


-- =====================================================================
-- Е7. Транзакції (звіт за період)
-- =====================================================================
SET @date_from = '2026-11-01', @date_to = '2026-11-30',
    @tr_type = NULL,            -- 'Дохід' / 'Витрата' / NULL — усі
    @tr_worker = NULL,          -- id лікаря (для оплат прийомів) / NULL
    @tr_purpose = NULL,         -- фрагмент призначення / NULL
    @min_revenue = NULL;        -- мінімальна виручка лікаря для Q7.3 / NULL

-- Q7.1. Список транзакцій за період з фільтрами
SELECT t.id                                       AS `№`,
       DATE_FORMAT(t.transaction_date, '%d.%m.%Y') AS `Дата`,
       t.transaction_type                         AS `Тип`,
       fn_money(t.amount)                         AS `Сума`,
       t.purpose                                  AS `Призначення`,
       CASE WHEN t.appointment_id IS NOT NULL THEN CONCAT('Прийом №', t.appointment_id)
            WHEN t.contract_id    IS NOT NULL THEN c.number
            ELSE '—' END                          AS `Джерело`,
       IFNULL(fn_short_name(w.last_name, w.first_name, w.middle_name), '—') AS `Працівник`
FROM transactions t
LEFT JOIN appointments a ON a.id = t.appointment_id
LEFT JOIN workers w      ON w.id = a.worker_id
LEFT JOIN contracts c    ON c.id = t.contract_id
WHERE t.transaction_date BETWEEN @date_from AND @date_to
  AND (@tr_type IS NULL OR t.transaction_type = @tr_type)
  AND (@tr_worker IS NULL OR a.worker_id = @tr_worker)
  AND (@tr_purpose IS NULL OR t.purpose LIKE CONCAT('%', @tr_purpose, '%'))
ORDER BY t.transaction_date, t.id;

-- Q7.2. Підсумки за період: надходження, витрати, сальдо
SELECT COUNT(*)                                                                     AS `Транзакцій`,
       fn_money(SUM(CASE WHEN transaction_type = 'Дохід'   THEN amount ELSE 0 END)) AS `Надходження`,
       fn_money(SUM(CASE WHEN transaction_type = 'Витрата' THEN amount ELSE 0 END)) AS `Витрати`,
       fn_money(SUM(CASE WHEN transaction_type = 'Дохід' THEN amount ELSE -amount END)) AS `Сальдо`
FROM transactions
WHERE transaction_date BETWEEN @date_from AND @date_to;

-- Q7.3. «Порахувати за працівником»: виручка від прийомів за період по лікарях (з порогом) і рядок «Разом»
SELECT fn_short_name(w.last_name, w.first_name, w.middle_name) AS `Працівник`,
       COUNT(*)                                                AS `Оплат`,
       fn_money(SUM(t.amount))                                 AS `Сума`
FROM transactions t
JOIN appointments a ON a.id = t.appointment_id
JOIN workers w ON w.id = a.worker_id
WHERE t.transaction_date BETWEEN @date_from AND @date_to
GROUP BY w.id, w.last_name, w.first_name, w.middle_name
HAVING SUM(t.amount) >= IFNULL(@min_revenue, 0)      -- «лише лікарі з виручкою від N грн»
UNION ALL
SELECT 'Разом', COUNT(*), fn_money(SUM(t.amount))
FROM transactions t
WHERE t.appointment_id IS NOT NULL
  AND t.transaction_date BETWEEN @date_from AND @date_to;

-- Q7.4. Додати транзакцію (поточна витрата без прийому й договору)
INSERT INTO transactions (transaction_type, amount, transaction_date, purpose, appointment_id, contract_id)
VALUES ('Витрата', 3200.00, '2026-11-26', 'Канцтовари для реєстратури', NULL, NULL);

-- Q7.5. Редагувати транзакцію
SET @id = LAST_INSERT_ID();
UPDATE transactions
SET amount = 3450.00, purpose = 'Канцтовари та папір для реєстратури'
WHERE id = @id;

-- Q7.6. Видалити транзакцію
-- (не вдасться, якщо на неї посилається партія складу чи обслуговування техніки — FK RESTRICT)
DELETE FROM transactions WHERE id = @id;

-- Q7.7. Рух коштів по днях із сальдо наростаючим підсумком (віконна функція SUM() OVER)
WITH daily AS (
    SELECT transaction_date AS day,
           SUM(CASE WHEN transaction_type = 'Дохід' THEN amount ELSE -amount END) AS net
    FROM transactions
    WHERE transaction_date BETWEEN @date_from AND @date_to
    GROUP BY transaction_date
)
SELECT DATE_FORMAT(day, '%d.%m.%Y')                                     AS `Дата`,
       fn_money(net)                                                    AS `За день`,
       fn_money(SUM(net) OVER (ORDER BY day ROWS UNBOUNDED PRECEDING))  AS `Сальдо з початку періоду`
FROM daily
ORDER BY day;


-- =====================================================================
-- Е8. Оформлення запису на прийом
-- =====================================================================
SET @patient = 23,            -- Пилипенко З. Т.
    @service = 1,             -- Первинна консультація
    @day     = '2026-12-01';

-- Q8.1. Крок «Послуга»: послуги, які зараз надає хоча б один лікар
SELECT sv.id               AS `№`,
       sv.name             AS `Послуга`,
       sv.duration_min     AS `Тривалість, хв`,
       COUNT(*)            AS `Лікарів`,
       fn_money(MIN(ws.price)) AS `Ціна від`
FROM services sv
JOIN worker_services ws ON ws.service_id = sv.id AND ws.is_active = TRUE
JOIN workers w ON w.id = ws.worker_id AND w.is_blocked = FALSE
GROUP BY sv.id, sv.name, sv.duration_min
ORDER BY sv.name;

-- Q8.2. Крок «Лікар»: хто надає обрану послугу і за якою ціною
SELECT ws.id                                                   AS `Позиція прайсу`,
       fn_short_name(w.last_name, w.first_name, w.middle_name) AS `Лікар`,
       sp.name                                                 AS `Спеціальність`,
       fn_money(ws.price)                                      AS `Ціна`
FROM worker_services ws
JOIN workers w ON w.id = ws.worker_id
LEFT JOIN specialities sp ON sp.id = w.speciality_id
WHERE ws.service_id = @service
  AND ws.is_active = TRUE
  AND w.is_blocked = FALSE
ORDER BY ws.price;

-- Q8.3. Крок «Вільний час»: 30-хвилинні слоти з графіка лікаря, не зайняті іншими записами
SET @worker_service = 1;      -- Шевченко А. М. — Первинна консультація (з результату Q8.2)

-- тривалість береться з довідника послуг, а не вводиться вручну
SELECT sv.duration_min INTO @duration
FROM worker_services ws JOIN services sv ON sv.id = ws.service_id
WHERE ws.id = @worker_service;

WITH RECURSIVE slots AS (
    SELECT TIMESTAMP(s.work_date, s.start_time) AS slot_start,
           TIMESTAMP(s.work_date, s.end_time)   AS day_end
    FROM worker_schedules s
    JOIN worker_services ws ON ws.worker_id = s.worker_id
    WHERE ws.id = @worker_service AND s.work_date = @day
    UNION ALL
    SELECT DATE_ADD(slot_start, INTERVAL 30 MINUTE), day_end
    FROM slots
    WHERE DATE_ADD(slot_start, INTERVAL 30 MINUTE) < day_end
)
SELECT DATE_FORMAT(sl.slot_start, '%H:%i') AS `Вільний час`
FROM slots sl
WHERE DATE_ADD(sl.slot_start, INTERVAL @duration MINUTE) <= sl.day_end
  AND NOT EXISTS (
        SELECT 1
        FROM appointments a
        JOIN worker_services ws ON ws.worker_id = a.worker_id
        WHERE ws.id = @worker_service
          AND a.status <> 'Відмінено'
          AND a.starts_at < DATE_ADD(sl.slot_start, INTERVAL @duration MINUTE)
          AND DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) > sl.slot_start)
ORDER BY sl.slot_start;

-- Q8.4. Збереження запису: прийом + послуга з ціною з прайсу (ціна й тривалість — з довідників)
SET @start = '2026-12-01 09:00:00';

START TRANSACTION;

-- повторна перевірка вільного часу; FOR UPDATE блокує записи лікаря до COMMIT,
-- щоб двоє реєстраторів не зайняли той самий час одночасно
SELECT COUNT(*) INTO @conflicts
FROM appointments a
JOIN worker_services ws ON ws.worker_id = a.worker_id
WHERE ws.id = @worker_service
  AND a.status <> 'Відмінено'
  AND a.starts_at < DATE_ADD(@start, INTERVAL @duration MINUTE)
  AND DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) > @start
FOR UPDATE;

INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min, status)
SELECT @patient, ws.worker_id, @start, @duration, 'Заплановано'
FROM worker_services ws
WHERE ws.id = @worker_service AND @conflicts = 0;

SET @new_appointment = IF(ROW_COUNT() > 0, LAST_INSERT_ID(), NULL);

INSERT INTO appointment_services (appointment_id, worker_service_id, price)
SELECT @new_appointment, ws.id, ws.price          -- ціна копіюється з прайсу на момент запису
FROM worker_services ws
WHERE ws.id = @worker_service AND @new_appointment IS NOT NULL;

COMMIT;

SELECT IF(@new_appointment IS NULL, 'Час зайнятий — запис не створено',
          CONCAT('Створено запис №', @new_appointment)) AS `Результат`;


-- =====================================================================
-- Е9. Працівники
-- =====================================================================
SET @show_blocked = FALSE;     -- «Показати звільнених»

-- Q9.1. Список працівників з роллю, спеціальністю, контактами й логіном
SELECT w.id                                                AS `№`,
       CONCAT_WS(' ', w.last_name, w.first_name, w.middle_name) AS `ПІБ`,
       LEFT(w.gender, 1)                                   AS `Стать`,
       DATE_FORMAT(w.birth_date, '%d.%m.%Y')               AS `Дата народж.`,
       r.name                                              AS `Роль`,
       IFNULL(sp.name, '—')                                AS `Спеціальність`,
       w.phone                                             AS `Телефон`,
       w.email                                             AS `Email`,
       w.login                                             AS `Логін`,
       IF(w.is_blocked, 'Звільнений', 'Працює')            AS `Статус`
FROM workers w
JOIN roles r ON r.id = w.role_id
LEFT JOIN specialities sp ON sp.id = w.speciality_id
WHERE (@show_blocked OR w.is_blocked = FALSE)
ORDER BY w.last_name, w.first_name;

-- Q9.2. Вхід у систему: застосунок за логіном отримує хеш і роль, а пароль перевіряє
-- функцією bcrypt на своєму боці (сам пароль у БД не передається й не зберігається)
SET @login = 'o.kovalenko';

SELECT w.id, w.password_hash, r.name AS role_name,
       fn_short_name(w.last_name, w.first_name, w.middle_name) AS user_name
FROM workers w
JOIN roles r ON r.id = w.role_id
WHERE w.login = @login AND w.is_blocked = FALSE;


-- =====================================================================
-- Е10. Графік роботи лікаря (сітка слотів із зайнятістю)
-- =====================================================================
SET @worker = 6, @week_from = '2026-11-25', @week_to = '2026-11-30';   -- Кравчук Д. С.

-- Q10.1. Сітка 30-хвилинних слотів графіка з пацієнтами
WITH RECURSIVE slots AS (
    SELECT s.work_date,
           TIMESTAMP(s.work_date, s.start_time) AS slot_start,
           TIMESTAMP(s.work_date, s.end_time)   AS day_end
    FROM worker_schedules s
    WHERE s.worker_id = @worker AND s.work_date BETWEEN @week_from AND @week_to
    UNION ALL
    SELECT work_date, DATE_ADD(slot_start, INTERVAL 30 MINUTE), day_end
    FROM slots
    WHERE DATE_ADD(slot_start, INTERVAL 30 MINUTE) < day_end
)
SELECT DATE_FORMAT(sl.work_date, '%d.%m.%Y') AS `Дата`,
       DATE_FORMAT(sl.slot_start, '%H:%i')   AS `Час`,
       CASE WHEN a.id IS NULL THEN 'вільно'
            WHEN a.starts_at = sl.slot_start THEN a.patient_name
            ELSE '(продовження прийому)' END AS `Зайнятість`
FROM slots sl
LEFT JOIN v_appointments_full a
       ON a.worker_id = @worker
      AND a.status <> 'Відмінено'
      AND a.starts_at <= sl.slot_start
      AND a.ends_at > sl.slot_start
ORDER BY sl.slot_start;


-- =====================================================================
-- Е12. Контракти (зі сплаченою сумою та залишком)
-- =====================================================================
SET @direction = NULL,        -- 'Оплата' / 'Дохід' / NULL
    @days_left = NULL;        -- «До кінця залишається ≤ N днів» / NULL

-- Q12.1. Список контрактів
SELECT id                                  AS `№`,
       SUBSTRING_INDEX(number, ' ', -1)    AS `Номер`,
       counterparty                        AS `Контрагент`,
       DATE_FORMAT(start_date, '%d.%m.%Y') AS `Початок`,
       DATE_FORMAT(end_date, '%d.%m.%Y')   AS `Кінець`,
       direction                           AS `Напрям`,
       fn_money(amount)                    AS `Сума`,
       fn_money(paid)                      AS `Сплачено`,
       fn_money(remaining)                 AS `Залишок`
FROM v_contract_balance
WHERE (@direction IS NULL OR direction = @direction)
  AND (@days_left IS NULL OR DATEDIFF(end_date, @today) BETWEEN 0 AND @days_left)
ORDER BY start_date;

-- Q12.2. Картка контрагента (відкривається з рядка контракту)
SET @counterparty = 7;        -- ТОВ «Агротех Інвест»

SELECT cp.name                                     AS `Контрагент`,
       IFNULL(cp.phone, '—')                       AS `Телефон`,
       (SELECT COUNT(*) FROM contracts c WHERE c.counterparty_id = cp.id) AS `Договорів`,
       (SELECT COUNT(*) FROM patients p
          JOIN contracts c ON c.id = p.contract_id
         WHERE c.counterparty_id = cp.id AND p.is_active = TRUE)        AS `Корпоративних пацієнтів`
FROM counterparties cp
WHERE cp.id = @counterparty;


-- =====================================================================
-- Е14. Записи на прийом
-- =====================================================================
SET @status = NULL, @worker = NULL, @date_from = '2026-11-16', @date_to = '2026-12-31';

-- Q14.1. Список записів з послугами, ціною, технікою й номером медзапису
SELECT id                                       AS `№`,
       DATE_FORMAT(starts_at, '%d.%m.%Y %H:%i') AS `Дата і час`,
       patient_name                             AS `Пацієнт`,
       doctor_name                              AS `Лікар`,
       services                                 AS `Послуга`,
       fn_money(total_price)                    AS `Ціна`,
       duration_min                             AS `Трив., хв`,
       status                                   AS `Статус`,
       IFNULL(devices, '—')                     AS `Техніка`,
       IFNULL(medical_record_id, '—')           AS `Мед. запис`
FROM v_appointments_full
WHERE starts_at BETWEEN @date_from AND CONCAT(@date_to, ' 23:59:59')
  AND (@status IS NULL OR status = @status)
  AND (@worker IS NULL OR worker_id = @worker)
ORDER BY starts_at
LIMIT 14 OFFSET 0;

-- Q14.2. Скасувати запис (кнопка «Скасувати запис»): статус, а не видалення
SET @id = 55;
UPDATE appointments SET status = 'Відмінено' WHERE id = @id AND status = 'Заплановано';

-- Q14.3. «Ненадійні записи»: пацієнти, що скасували запис або не з'явилися щонайменше N разів
SET @min_missed = 1;

SELECT patient_name                                     AS `Пацієнт`,
       SUM(status = 'Не з''явився')                     AS `Неявок`,
       SUM(status = 'Відмінено')                        AS `Скасовано`,
       COUNT(*)                                         AS `Усього записів`
FROM v_appointments_full
GROUP BY patient_id, patient_name
HAVING SUM(status IN ('Не з''явився', 'Відмінено')) >= @min_missed
ORDER BY `Неявок` DESC, `Скасовано` DESC, patient_name;


-- =====================================================================
-- Е15. Склад (партії)
-- =====================================================================
SET @expiring_days = NULL;    -- «Термін дії спливає»: N днів / NULL — усі партії

-- Q15.1. Партії з матеріалом, ціною, залишком і терміном придатності
SELECT sb.id                                       AS `№`,
       c.name                                      AS `Матеріал`,
       fn_money(c.unit_cost)                       AS `Ціна/од.`,
       wh.name                                     AS `Місце зберігання`,
       CONCAT(sb.remaining_quantity, ' / ', sb.initial_quantity) AS `Залишок`,
       sb.status                                   AS `Статус`,
       CONCAT('№', sb.transaction_id)              AS `Транзакція`,
       IFNULL(sb.storage_conditions, '—')          AS `Умови зберігання`,
       DATE_FORMAT(sb.expiration_date, '%d.%m.%Y') AS `Придатний до`,
       DATEDIFF(sb.expiration_date, @today)        AS `Днів до кінця терміну`
FROM stock_batches sb
JOIN consumables c ON c.id = sb.consumable_id
JOIN warehouses wh ON wh.id = sb.warehouse_id
WHERE (@expiring_days IS NULL
       OR (sb.remaining_quantity > 0 AND DATEDIFF(sb.expiration_date, @today) <= @expiring_days))
ORDER BY sb.id;

-- Q15.2. «Групувати за умовами зберігання»: скільки партій і одиниць у кожних умовах
SELECT IFNULL(storage_conditions, 'без особливих умов') AS `Умови зберігання`,
       COUNT(*)                                         AS `Партій`,
       SUM(remaining_quantity)                          AS `Одиниць у залишку`
FROM stock_batches
GROUP BY storage_conditions
ORDER BY `Партій` DESC;


-- =====================================================================
-- Е16. Використання партії
-- =====================================================================
SET @batch = 1;               -- партія №1 «Шприц 5 мл»

-- Q16.1. Журнал використання з залишком після кожного списання
-- (віконна функція SUM() OVER: накопичена кількість у межах партії)
SELECT u.id                                    AS `№`,
       DATE_FORMAT(u.used_on, '%d.%m.%Y')      AS `Дата`,
       u.quantity                              AS `Кількість`,
       IFNULL(CONCAT('Прийом №', u.appointment_id), 'поза прийомом') AS `Прийом`,
       fn_short_name(w.last_name, w.first_name, w.middle_name)    AS `Працівник`,
       sb.initial_quantity
         - SUM(u.quantity) OVER (ORDER BY u.used_on, u.id ROWS UNBOUNDED PRECEDING) AS `Залишок після`
FROM utilizations u
JOIN stock_batches sb ON sb.id = u.stock_batch_id
JOIN workers w ON w.id = u.worker_id
WHERE u.stock_batch_id = @batch
ORDER BY u.used_on, u.id;

-- Q16.2. Додати запис про використання (тригери БП-10 перевіряють і зменшують залишок)
INSERT INTO utilizations (stock_batch_id, appointment_id, worker_id, quantity, used_on)
VALUES (@batch, NULL, 10, 2, @today);


-- =====================================================================
-- Е18. Медична техніка
-- =====================================================================
-- Q18.1. Техніка з днями до кінця ліцензії, датою наступного ТО й телефоном сервісу
SELECT id                                              AS `№`,
       name                                            AS `Назва`,
       producer                                        AS `Виробник`,
       serial_number                                   AS `Серійний №`,
       license_number                                  AS `№ ліцензії`,
       DATE_FORMAT(license_expires_on, '%d.%m.%Y')     AS `Ліцензія до`,
       CASE WHEN license_expires_on < @today
            THEN CONCAT('прострочено (', DATEDIFF(@today, license_expires_on), ')')
            ELSE DATEDIFF(license_expires_on, @today) END AS `Днів до кінця`,
       status                                          AS `Статус`,
       IFNULL(DATE_FORMAT(next_service_date, '%d.%m.%Y'), '—') AS `Наст. ТО`,
       service_phone                                   AS `Сервіс`,
       warehouse                                       AS `Місце зберігання`
FROM v_device_license
ORDER BY id;


-- =====================================================================
-- Е19. Журнал обслуговувань техніки
-- =====================================================================
SET @device = NULL;           -- id техніки / NULL — уся техніка

-- Q19.1. Огляди й ремонти з вартістю робіт (сума — з транзакції оплати)
SELECT dm.id                                          AS `№`,
       md.name                                        AS `Техніка`,
       dm.maintenance_type                            AS `Вид робіт`,
       DATE_FORMAT(dm.service_date, '%d.%m.%Y')       AS `Дата`,
       dm.description                                 AS `Опис`,
       IFNULL(DATE_FORMAT(dm.next_service_date, '%d.%m.%Y'), '—') AS `Наступний огляд`,
       fn_money(t.amount)                             AS `Вартість`,
       CONCAT('№', dm.transaction_id)                 AS `Транзакція`
FROM device_maintenances dm
JOIN medical_devices md ON md.id = dm.medical_device_id
JOIN transactions t     ON t.id  = dm.transaction_id
WHERE (@device IS NULL OR dm.medical_device_id = @device)
ORDER BY dm.service_date;
