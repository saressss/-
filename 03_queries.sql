USE medical_centre;
-- E2 : Пацієнти

SET @search = NULL, @family_doctor = NULL, @age = NULL, @type = NULL, @activeness = TRUE, @gender = NULL;

-- Q2.1. Список пацієнтів з пошуком, фільтрами й пагінацією
SELECT patients.id AS '№', -- Загальний вивід
CONCAT(patients.last_name, ' ',patients.first_name, ' ', patients.middle_name) AS 'ПІБ', 
patients.phone AS 'Телефон', date_format(patients.birth_date, '%d.%m.%Y') AS 'Дата народж.', LEFT(patients.gender, 1) AS 'Стать', 
patient_types.name AS 'Тип', 
IFNULL(CONCAT(workers.last_name, ' ', LEFT(workers.first_name, 1), '. ', LEFT(workers.middle_name, 1), '.'), '-') AS 'Сімейний лікар',
IF(patients.is_active, 'Активний', 'Архів') AS 'Статус'
FROM patients
JOIN patient_types ON patients.patient_type_id = patient_types.id
LEFT JOIN workers ON patients.family_doctor_id = workers.id 
WHERE patients.is_active = @activeness -- За статусом
AND (@type IS NULL OR patient_types.id = @type) -- За типом
AND (@search IS NULL OR CONCAT(patients.last_name, ' ',patients.first_name, ' ', patients.middle_name) LIKE CONCAT('%', @search, '%')) -- За ПІБом
AND (@family_doctor IS NULL OR patients.family_doctor_id = @family_doctor) -- За сімейним лікарем
AND (@age IS NULL OR TIMESTAMPDIFF(YEAR, patients.birth_date, current_date()) >= @age) -- Пошук за віком
AND (@gender IS NULL OR patients.gender = @gender) -- Пошук за статтю
ORDER BY patients.id LIMIT 14 OFFSET 0; 

-- Q2.2. Кількість пацієнтів для пагінації («показано 1–14 з N»)
SELECT COUNT(*) AS `Усього`
FROM patients
JOIN patient_types ON patients.patient_type_id = patient_types.id
LEFT JOIN workers ON patients.family_doctor_id = workers.id
WHERE patients.is_active = @activeness
AND (@type IS NULL OR patient_types.id = @type)
AND (@search IS NULL OR CONCAT(patients.last_name, ' ', patients.first_name, ' ', patients.middle_name) LIKE CONCAT('%', @search, '%'))
AND (@family_doctor IS NULL OR patients.family_doctor_id = @family_doctor)
AND (@gender IS NULL OR patients.gender = @gender)
AND (@age IS NULL OR TIMESTAMPDIFF(YEAR, patients.birth_date, CURRENT_DATE()) >= @age);

-- Е2. Дії з кнопок (форми «Додати пацієнта», «Редагувати пацієнта», діалог деактивації)

SET @last_name = 'Мирошниченко', @first_name = 'Іван', @middle_name = 'Петрович', -- Q2.3. Додати пацієнта (форма «Додати пацієнта»)
    @phone = '+380671112233', @birth_date = '1989-04-17', @gender = 'Чоловік',
    @patient_type = 1, @family_doctor = 4;    -- 1 = Дорослий, 4 = Шевченко А. М. (може бути NULL)

INSERT INTO patients (last_name, first_name, middle_name, phone, birth_date, gender, patient_type_id, family_doctor_id)
VALUES (@last_name, @first_name, @middle_name, @phone, @birth_date, @gender, @patient_type, @family_doctor);

SELECT LAST_INSERT_ID() AS `Id нового пацієнта`;   -- id, який отримав новий запис

-- Q2.4. Редагувати пацієнта (форма «Редагувати пацієнта», № 11 — Тимошенко Л. В.)
-- Спершу форма підтягує поточні значення обраного пацієнта:
SET @id = 11;

SELECT last_name, first_name, middle_name, phone, DATE_FORMAT(birth_date, '%d.%m.%Y') AS birth_date,
       gender, patient_type_id, family_doctor_id, is_active
FROM patients
WHERE id = @id;

-- Після натискання «зберегти» оновлюються всі поля форми:
SET @last_name = 'Тимошенко', @first_name = 'Людмила', @middle_name = 'Василівна',
    @phone = '+380502229911', @birth_date = '1960-10-08', @gender = 'Жінка',
    @patient_type = 3, @family_doctor = 4;    -- змінено номер телефону

UPDATE patients
SET last_name        = @last_name,
    first_name       = @first_name,
    middle_name      = @middle_name,
    phone            = @phone,
    birth_date       = @birth_date,
    gender           = @gender,
    patient_type_id  = @patient_type,
    family_doctor_id = @family_doctor
WHERE id = @id;

-- Q2.5. Деактивувати пацієнта (діалог «Деактивувати пацієнта?», № 8 — Король А. В.)
-- Картку не видаляємо: прийоми, медичні записи й оплати залишаються в історії.
SET @id = 8;

UPDATE patients
SET is_active = FALSE
WHERE id = @id AND is_active = TRUE;

SELECT ROW_COUNT() AS `Деактивовано записів`;   -- 1 — успішно, 0 — пацієнт уже в архіві

-- =====================================================================
-- Дата «сьогодні» для всіх запитів нижче.
-- За замовчуванням — поточна дата сервера. Щоб показати макет так, як на
-- скріншотах (тестові дані «живуть» навколо 24.11.2026), розкоментуйте другий рядок.
-- =====================================================================
SET @today = '2026-11-24';
-- SET @today = '2026-11-24';


-- =====================================================================
-- Е1. Головна (дашборд)
-- =====================================================================

-- Q1.1. Чотири лічильники
SELECT
    (SELECT COUNT(*) FROM patients WHERE is_active = TRUE) AS `Пацієнтів (активних)`,
    (SELECT COUNT(*) FROM appointments
      WHERE DATE(starts_at) = @today AND status <> 'Відмінено') AS `Записів на сьогодні`,
    (SELECT IFNULL(SUM(amount), 0) FROM transactions
      WHERE transaction_type = 'Дохід'
        AND transaction_date BETWEEN DATE_FORMAT(@today, '%Y-%m-01') AND LAST_DAY(@today)) AS `Надходження за місяць`,
    (SELECT COUNT(*) FROM medical_devices
      WHERE license_expires_on BETWEEN @today AND DATE_ADD(@today, INTERVAL 30 DAY)) AS `Ліцензії спливають (≤30 дн.)`;

-- Q1.2. Записи на сьогодні
SELECT DATE_FORMAT(a.starts_at, '%H:%i') AS `Час`,
       CONCAT(p.last_name, ' ', LEFT(p.first_name, 1), '. ', LEFT(p.middle_name, 1), '.') AS `Пацієнт`,
       CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Лікар`,
       a.status AS `Статус`
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN workers  w ON w.id = a.worker_id
WHERE DATE(a.starts_at) = @today AND a.status <> 'Відмінено'
ORDER BY a.starts_at;

-- Q1.3. ТОП-5 лікарів за поточний місяць (кількість проведених прийомів і виручка)
-- RANK() — віконна функція: однакова кількість прийомів дає однакове місце
SELECT RANK() OVER (ORDER BY COUNT(DISTINCT a.id) DESC) AS `Місце`,
       CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Лікар`,
       COUNT(DISTINCT a.id) AS `Прийомів`,
       SUM(s.price) AS `Виручка`
FROM appointments a
JOIN workers w ON w.id = a.worker_id
JOIN appointment_services s ON s.appointment_id = a.id
WHERE a.status = 'Закінчено'
  AND a.starts_at >= DATE_FORMAT(@today, '%Y-%m-01')
  AND a.starts_at <  DATE_ADD(LAST_DAY(@today), INTERVAL 1 DAY)
GROUP BY w.id, w.last_name, w.first_name, w.middle_name
ORDER BY `Прийомів` DESC, `Виручка` DESC
LIMIT 5;

-- Q1.4. Останні 5 транзакцій
SELECT DATE_FORMAT(transaction_date, '%d.%m.%Y') AS `Дата`,
       transaction_type AS `Тип`,
       amount AS `Сума`,
       purpose AS `Призначення`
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
FROM medical_devices
WHERE license_expires_on <= DATE_ADD(@today, INTERVAL 30 DAY)
UNION ALL
SELECT 'Техніка', CONCAT('«', name, '» — статус «', status, '»')
FROM medical_devices
WHERE status <> 'Працює';


-- =====================================================================
-- Е3. Картка пацієнта
-- =====================================================================
SET @id = 11;

-- Q3.1. Шапка картки пацієнта
SELECT last_name, first_name, middle_name,
CONCAT(TIMESTAMPDIFF(YEAR, birth_date, current_date()), ' (', date_format(birth_date, '%d.%m.%Y'), ')' ) AS 'Вік', 
CONCAT(gender, '-', patient_types.name)
FROM patients
JOIN patient_types ON patients.patient_type_id = patient_types.id
WHERE patients.id = @id;

-- Q3.2. Медичні записи пацієнта (таблиця в центрі картки)
-- GROUP BY + GROUP_CONCAT(DISTINCT ...): один рядок на медзапис, навіть якщо в нього
-- кілька послуг, діагнозів чи аналізів (без групування рядки «розмножуються»)
SELECT mr.id AS '№', date_format(mr.record_date, '%d.%m.%Y') AS 'Дата',
CONCAT('№', a.id, ' - ', GROUP_CONCAT(DISTINCT s.name SEPARATOR ', ')) AS 'Прийом',
CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS 'Лікар',
GROUP_CONCAT(DISTINCT SUBSTRING_INDEX(d.name, ' ', 1) SEPARATOR ', ') AS 'Код',
IFNULL(GROUP_CONCAT(DISTINCT tt.name SEPARATOR ', '), '-') AS 'Лікування',
IFNULL(GROUP_CONCAT(DISTINCT an.name SEPARATOR ', '), '-') AS 'Аналізи',
IFNULL(CONCAT(date_format(s_l.start_date, '%d.%m'), '-', date_format(s_l.end_date, '%d.%m')), '-') AS 'Лікарняний'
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
SELECT an.name AS `Аналіз`,
       IFNULL(cp.name, 'у центрі') AS `Лабораторія`,
       IFNULL(mra.result, 'очікується') AS `Результат`
FROM medical_record_analyses mra
JOIN analyses an ON an.id = mra.analysis_id
LEFT JOIN counterparties cp ON cp.id = an.counterparty_id
WHERE mra.medical_record_id = @record;

-- діагнози: код і назва окремо
SELECT SUBSTRING_INDEX(d.name, ' ', 1) AS `Код`,
       SUBSTRING(d.name, LOCATE(' ', d.name) + 1) AS `Діагноз`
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

-- Q4.1. Список «Прийом» у формі: прийоми лікаря, для яких ще немає медичного запису
SET @doctor = 8;   -- Поліщук В. І.

SELECT a.id AS `№ прийому`,
       DATE_FORMAT(a.starts_at, '%d.%m.%Y %H:%i') AS `Дата і час`,
       CONCAT(p.last_name, ' ', LEFT(p.first_name, 1), '. ', LEFT(p.middle_name, 1), '.') AS `Пацієнт`,
       a.status AS `Статус`
FROM appointments a
JOIN patients p ON p.id = a.patient_id
LEFT JOIN medical_records mr ON mr.appointment_id = a.id
WHERE a.worker_id = @doctor
  AND a.status IN ('Заплановано', 'Закінчено')
  AND mr.id IS NULL                  -- медзапису ще немає
  AND a.starts_at <= NOW()
ORDER BY a.starts_at DESC;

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
SELECT @record, @analysis, NULL FROM DUAL WHERE @analysis IS NOT NULL;   -- результат внесуть пізніше (Е20)

INSERT INTO sick_leaves (medical_record_id, start_date, end_date)
SELECT @record, @sick_start, @sick_end FROM DUAL WHERE @sick_start IS NOT NULL;

-- прийом вважається проведеним
UPDATE appointments SET status = 'Закінчено' WHERE id = @appointment;

COMMIT;


-- =====================================================================
-- Е5. Редагувати запис на прийом
-- =====================================================================
SET @id = 62;   -- Бондаренко Н. О., 01.12.2026 14:00

-- Q5.1. Поточні значення для форми
SELECT a.id AS `№`,
       CONCAT(p.last_name, ' ', LEFT(p.first_name, 1), '. ', LEFT(p.middle_name, 1), '.') AS `Пацієнт`,
       CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Лікар`,
       GROUP_CONCAT(sv.name ORDER BY sv.name SEPARATOR ', ') AS `Послуга`,
       DATE_FORMAT(a.starts_at, '%d.%m.%Y %H:%i') AS `Дата і час`,
       a.duration_min AS `Тривалість, хв`,
       SUM(asv.price) AS `Ціна (зафіксована)`,
       a.status AS `Статус`
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN workers  w ON w.id = a.worker_id
JOIN appointment_services asv ON asv.appointment_id = a.id
JOIN worker_services ws ON ws.id = asv.worker_service_id
JOIN services sv ON sv.id = ws.service_id
WHERE a.id = @id
GROUP BY a.id, p.last_name, p.first_name, p.middle_name, w.last_name, w.first_name, w.middle_name,
         a.starts_at, a.duration_min, a.status;

-- Q5.2. Перенесення на інший час: спершу перевірка, чи не зайнятий новий час у лікаря
SET @new_start = '2026-12-01 15:00:00';

SELECT COUNT(*) INTO @conflicts
FROM appointments x
JOIN appointments a ON a.id = @id
WHERE x.worker_id = a.worker_id
  AND x.id <> a.id
  AND x.status <> 'Відмінено'
  AND x.starts_at < DATE_ADD(@new_start, INTERVAL a.duration_min MINUTE)
  AND DATE_ADD(x.starts_at, INTERVAL x.duration_min MINUTE) > @new_start;

UPDATE appointments
SET starts_at = @new_start
WHERE id = @id AND @conflicts = 0;          -- якщо час зайнятий, оновиться 0 рядків

SELECT @conflicts AS `Накладок`, ROW_COUNT() AS `Оновлено`;

-- Q5.3. Зміна статусу: пацієнт не з'явився на прийом №58 (26.11.2026)
SET @id = 58;
UPDATE appointments SET status = 'Не з''явився' WHERE id = @id AND status = 'Заплановано';


-- =====================================================================
-- Е6. Деактивація (діалог підтвердження)
-- =====================================================================

-- Q6.1. Що побачить користувач у діалозі: кого деактивують і чого це торкнеться
SET @id = 8;

SELECT CONCAT('№', p.id, ' · ', p.last_name, ' ', p.first_name, ' ', p.middle_name) AS `Пацієнт`,
       (SELECT COUNT(*) FROM appointments a WHERE a.patient_id = p.id AND a.status = 'Закінчено') AS `Проведених прийомів (залишаться в історії)`,
       (SELECT COUNT(*) FROM appointments a WHERE a.patient_id = p.id AND a.status = 'Заплановано' AND a.starts_at > NOW()) AS `Майбутніх записів (буде скасовано)`
FROM patients p
WHERE p.id = @id;

-- Q6.2. Деактивація пацієнта разом зі скасуванням його майбутніх записів
START TRANSACTION;
UPDATE patients SET is_active = FALSE WHERE id = @id;
UPDATE appointments SET status = 'Відмінено'
WHERE patient_id = @id AND status = 'Заплановано' AND starts_at > NOW();
COMMIT;

-- Q6.3. Звільнення працівника (той самий діалог для працівників):
-- обліковий запис блокується, його послуги знімаються з прайсу, історія лишається
SET @worker = 9;   -- Лисенко М. С.

START TRANSACTION;
UPDATE workers SET is_blocked = TRUE WHERE id = @worker;
UPDATE worker_services SET is_active = FALSE WHERE worker_id = @worker;
COMMIT;


-- =====================================================================
-- Е7. Транзакції (звіт за період)
-- =====================================================================
SET @date_from = '2026-11-01', @date_to = '2026-11-30',
    @tr_type = NULL,            -- 'Дохід' / 'Витрата' / NULL — усі
    @tr_worker = NULL,          -- id лікаря (для оплат прийомів) / NULL
    @tr_purpose = NULL,         -- фрагмент призначення / NULL
    @min_revenue = NULL;        -- мінімальна виручка лікаря для Q7.3 / NULL

-- Q7.1. Список транзакцій за період з фільтрами
SELECT t.id AS `№`,
       DATE_FORMAT(t.transaction_date, '%d.%m.%Y') AS `Дата`,
       t.transaction_type AS `Тип`,
       t.amount AS `Сума`,
       t.purpose AS `Призначення`,
       CASE WHEN t.appointment_id IS NOT NULL THEN CONCAT('Прийом №', t.appointment_id)
            WHEN t.contract_id    IS NOT NULL THEN c.number
            ELSE '—' END AS `Джерело`,
       IFNULL(CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.'), '—') AS `Працівник`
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
SELECT COUNT(*) AS `Транзакцій`,
       SUM(CASE WHEN transaction_type = 'Дохід'   THEN amount ELSE 0 END) AS `Надходження`,
       SUM(CASE WHEN transaction_type = 'Витрата' THEN amount ELSE 0 END) AS `Витрати`,
       SUM(CASE WHEN transaction_type = 'Дохід' THEN amount ELSE -amount END) AS `Сальдо`
FROM transactions
WHERE transaction_date BETWEEN @date_from AND @date_to;

-- Q7.3. «Порахувати за працівником»: виручка від прийомів за період по лікарях (з порогом) і рядок «Разом»
SELECT CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Працівник`,
       COUNT(*) AS `Оплат`,
       SUM(t.amount) AS `Сума`
FROM transactions t
JOIN appointments a ON a.id = t.appointment_id
JOIN workers w ON w.id = a.worker_id
WHERE t.transaction_date BETWEEN @date_from AND @date_to
GROUP BY w.id, w.last_name, w.first_name, w.middle_name
HAVING SUM(t.amount) >= IFNULL(@min_revenue, 0)      -- «лише лікарі з виручкою від N грн»
UNION ALL
SELECT 'Разом', COUNT(*), SUM(t.amount)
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


-- =====================================================================
-- Е8. Оформлення запису на прийом
-- =====================================================================
SET @patient = 23,            -- Пилипенко З. Т.
    @service = 1,             -- Первинна консультація
    @day     = '2026-12-01';

-- Q8.1. Крок «Послуга»: послуги, які зараз надає хоча б один лікар
SELECT sv.id AS `№`, sv.name AS `Послуга`, COUNT(*) AS `Лікарів`, MIN(ws.price) AS `Ціна від`
FROM services sv
JOIN worker_services ws ON ws.service_id = sv.id AND ws.is_active = TRUE
JOIN workers w ON w.id = ws.worker_id AND w.is_blocked = FALSE
GROUP BY sv.id, sv.name
ORDER BY sv.name;

-- Q8.2. Крок «Лікар»: хто надає обрану послугу і за якою ціною
SELECT ws.id AS `Позиція прайсу`,
       CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Лікар`,
       sp.name AS `Спеціальність`,
       ws.price AS `Ціна`
FROM worker_services ws
JOIN workers w ON w.id = ws.worker_id
LEFT JOIN specialities sp ON sp.id = w.speciality_id
WHERE ws.service_id = @service
  AND ws.is_active = TRUE
  AND w.is_blocked = FALSE
ORDER BY ws.price;

-- Q8.3. Крок «Вільний час»: 30-хвилинні слоти з графіка лікаря, не зайняті іншими записами
SET @worker_service = 1;      -- Шевченко А. М. — Первинна консультація (з результату Q8.2)
SET @duration = 30;           -- тривалість послуги, хв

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

-- Q8.4. Збереження запису: прийом + послуга з ціною з прайсу (ціна фіксується)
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
       DATE_FORMAT(sl.slot_start, '%H:%i') AS `Час`,
       CASE WHEN a.id IS NULL THEN 'вільно'
            WHEN a.starts_at = sl.slot_start
                 THEN CONCAT(p.last_name, ' ', LEFT(p.first_name, 1), '. ', LEFT(p.middle_name, 1), '.')
            ELSE '(продовження прийому)' END AS `Зайнятість`
FROM slots sl
LEFT JOIN appointments a
       ON a.worker_id = @worker
      AND a.status <> 'Відмінено'
      AND a.starts_at <= sl.slot_start
      AND DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) > sl.slot_start
LEFT JOIN patients p ON p.id = a.patient_id
ORDER BY sl.slot_start;


-- =====================================================================
-- Е12. Контракти (зі сплаченою сумою та залишком)
-- =====================================================================
SET @direction = NULL,        -- 'Оплата' / 'Дохід' / NULL
    @days_left = NULL;        -- «До кінця залишається ≤ N днів» / NULL

-- Q12.1. Список контрактів
SELECT c.id AS `№`,
       SUBSTRING_INDEX(c.number, ' ', -1) AS `Номер`,
       cp.name AS `Контрагент`,
       DATE_FORMAT(c.start_date, '%d.%m.%Y') AS `Початок`,
       DATE_FORMAT(c.end_date, '%d.%m.%Y') AS `Кінець`,
       c.direction AS `Напрям`,
       c.amount AS `Сума`,
       IFNULL(pd.paid, 0) AS `Сплачено`,
       c.amount - IFNULL(pd.paid, 0) AS `Залишок`
FROM contracts c
JOIN counterparties cp ON cp.id = c.counterparty_id
LEFT JOIN (SELECT contract_id, SUM(amount) AS paid
           FROM transactions
           WHERE contract_id IS NOT NULL
           GROUP BY contract_id) pd ON pd.contract_id = c.id
WHERE (@direction IS NULL OR c.direction = @direction)
  AND (@days_left IS NULL OR DATEDIFF(c.end_date, @today) BETWEEN 0 AND @days_left)
ORDER BY c.start_date;


-- =====================================================================
-- Е14. Записи на прийом
-- =====================================================================
SET @status = NULL, @worker = NULL, @date_from = '2026-11-16', @date_to = '2026-12-31';

-- Q14.1. Список записів з послугами, ціною, технікою й номером медзапису
SELECT a.id AS `№`,
       DATE_FORMAT(a.starts_at, '%d.%m.%Y %H:%i') AS `Дата і час`,
       CONCAT(p.last_name, ' ', LEFT(p.first_name, 1), '. ', LEFT(p.middle_name, 1), '.') AS `Пацієнт`,
       CONCAT(w.last_name, ' ', LEFT(w.first_name, 1), '. ', LEFT(w.middle_name, 1), '.') AS `Лікар`,
       (SELECT GROUP_CONCAT(sv.name SEPARATOR ', ')
          FROM appointment_services asv
          JOIN worker_services ws ON ws.id = asv.worker_service_id
          JOIN services sv ON sv.id = ws.service_id
         WHERE asv.appointment_id = a.id) AS `Послуга`,
       (SELECT SUM(asv.price) FROM appointment_services asv WHERE asv.appointment_id = a.id) AS `Ціна`,
       a.duration_min AS `Трив., хв`,
       a.status AS `Статус`,
       IFNULL((SELECT GROUP_CONCAT(md.name SEPARATOR ', ')
                 FROM appointment_devices ad
                 JOIN medical_devices md ON md.id = ad.medical_device_id
                WHERE ad.appointment_id = a.id), '—') AS `Техніка`,
       IFNULL(mr.id, '—') AS `Мед. запис`
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN workers  w ON w.id = a.worker_id
LEFT JOIN medical_records mr ON mr.appointment_id = a.id
WHERE a.starts_at BETWEEN @date_from AND CONCAT(@date_to, ' 23:59:59')
  AND (@status IS NULL OR a.status = @status)
  AND (@worker IS NULL OR a.worker_id = @worker)
ORDER BY a.starts_at
LIMIT 14 OFFSET 0;

-- Q14.2. Скасувати запис (кнопка «Скасувати запис»): статус, а не видалення
SET @id = 55;
UPDATE appointments SET status = 'Відмінено' WHERE id = @id AND status = 'Заплановано';


-- =====================================================================
-- Е15. Склад (партії)
-- =====================================================================
SET @expiring_days = NULL;    -- «Термін дії спливає»: N днів / NULL — усі партії

-- Q15.1. Партії з матеріалом, ціною, залишком і терміном придатності
SELECT sb.id AS `№`,
       c.name AS `Матеріал`,
       c.unit_cost AS `Ціна/од.`,
       wh.name AS `Місце зберігання`,
       CONCAT(sb.remaining_quantity, ' / ', sb.initial_quantity) AS `Залишок`,
       sb.status AS `Статус`,
       CONCAT('№', sb.transaction_id) AS `Транзакція`,
       IFNULL(sb.storage_conditions, '—') AS `Умови зберігання`,
       DATE_FORMAT(sb.expiration_date, '%d.%m.%Y') AS `Придатний до`,
       DATEDIFF(sb.expiration_date, @today) AS `Днів до кінця терміну`
FROM stock_batches sb
JOIN consumables c ON c.id = sb.consumable_id
JOIN warehouses wh ON wh.id = sb.warehouse_id
WHERE (@expiring_days IS NULL
       OR (sb.remaining_quantity > 0 AND DATEDIFF(sb.expiration_date, @today) <= @expiring_days))
ORDER BY sb.id;

-- Q15.2. «Групувати за умовами зберігання»: скільки партій і одиниць у кожних умовах
SELECT IFNULL(storage_conditions, 'без особливих умов') AS `Умови зберігання`,
       COUNT(*) AS `Партій`,
       SUM(remaining_quantity) AS `Одиниць у залишку`
FROM stock_batches
GROUP BY storage_conditions
ORDER BY `Партій` DESC;


-- =====================================================================
-- Е18. Медична техніка
-- =====================================================================
-- Q18.1. Техніка з днями до кінця ліцензії та датою наступного ТО
SELECT md.id AS `№`,
       md.name AS `Назва`,
       md.producer AS `Виробник`,
       md.serial_number AS `Серійний №`,
       md.license_number AS `№ ліцензії`,
       DATE_FORMAT(md.license_expires_on, '%d.%m.%Y') AS `Ліцензія до`,
       CASE WHEN md.license_expires_on < @today
            THEN CONCAT('прострочено (', DATEDIFF(@today, md.license_expires_on), ')')
            ELSE DATEDIFF(md.license_expires_on, @today) END AS `Днів до кінця`,
       md.status AS `Статус`,
       IFNULL(DATE_FORMAT(MAX(dm.next_service_date), '%d.%m.%Y'), '—') AS `Наст. ТО`,
       wh.name AS `Місце зберігання`
FROM medical_devices md
JOIN warehouses wh ON wh.id = md.warehouse_id
LEFT JOIN device_maintenances dm ON dm.medical_device_id = md.id
GROUP BY md.id, md.name, md.producer, md.serial_number, md.license_number,
         md.license_expires_on, md.status, wh.name
ORDER BY md.id;
