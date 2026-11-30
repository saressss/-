-- =====================================================================
-- 03_objects.sql — об'єкти БД для ІС «Медичний центр»
-- СУБД: MySQL 8.0. Порядок запуску: 01_schema → 02_seed → 03_objects → 04_queries
--
-- Зміст:
--   1. Функції fn_short_name і fn_money
--   2. Представлення (VIEW)
--   3. Тригери (бізнес-правила БП-3, БП-4, БП-5, БП-8, БП-10, БП-11, БП-15)
--   4. Збережені процедури з транзакціями (Е4, Е6, Е8) і пагінація (Е2)
--   5. Індекси: перевірка ефективності через EXPLAIN
--   6. Автоматичні тести (підрозділ 4.5): CALL sp_run_tests();
--   7. Ролі та користувачі БД (підрозділ 3.6, таблиця 3.32)
--
-- Скрипт можна запускати повторно: кожен об'єкт спершу видаляється (IF EXISTS).
-- =====================================================================

USE medical_centre;


-- =====================================================================
-- 1. ФУНКЦІЯ
-- =====================================================================

DROP FUNCTION IF EXISTS fn_short_name;
DROP FUNCTION IF EXISTS fn_money;

DELIMITER $$
-- «Шевченко», «Андрій», «Миколайович» → «Шевченко А. М.»;
-- без по батькові (іноземці, middle_name IS NULL): «Сміт», «Джон», NULL → «Сміт Д.»
CREATE FUNCTION fn_short_name(p_last VARCHAR(50), p_first VARCHAR(50), p_middle VARCHAR(50))
RETURNS VARCHAR(60)
DETERMINISTIC NO SQL
BEGIN
    IF p_last IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN CONCAT(p_last, ' ', LEFT(p_first, 1), '.',
                  IF(p_middle IS NULL OR p_middle = '', '', CONCAT(' ', LEFT(p_middle, 1), '.')));
END$$

-- Грошова сума у форматі інтерфейсу: 1800 → «1 800,00 ₴», -59090 → «-59 090,00 ₴».
-- FORMAT(x, 2) дає «1,800.00»; кома тисяч замінюється пробілом, крапка — комою.
CREATE FUNCTION fn_money(p_amount DECIMAL(14,2))
RETURNS VARCHAR(30)
DETERMINISTIC NO SQL
BEGIN
    IF p_amount IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN CONCAT(REPLACE(REPLACE(FORMAT(p_amount, 2), ',', ' '), '.', ','), ' ₴');
END$$
DELIMITER ;


-- =====================================================================
-- 2. ПРЕДСТАВЛЕННЯ (VIEW)
-- =====================================================================

-- 2.1. Список пацієнтів (Е2, Е3, Е6): усе, що показує таблиця, плюс id для фільтрів.
--      Стовпець age рахується від CURDATE() для застосунку; запити скрипта 04_queries
--      рахують вік від @today, щоб результати відтворювалися на тестових даних.
CREATE OR REPLACE VIEW v_patients_list AS
SELECT p.id,
       CONCAT_WS(' ', p.last_name, p.first_name, p.middle_name) AS full_name,
       p.last_name,
       p.phone,
       p.birth_date,
       TIMESTAMPDIFF(YEAR, p.birth_date, CURDATE())   AS age,
       p.gender,
       p.patient_type_id,
       pt.name                                        AS patient_type,
       p.family_doctor_id,
       fn_short_name(w.last_name, w.first_name, w.middle_name) AS family_doctor,
       p.is_active
FROM patients p
JOIN patient_types pt ON pt.id = p.patient_type_id
LEFT JOIN workers w   ON w.id = p.family_doctor_id;

-- 2.2. Повна інформація про запис на прийом (Е1, Е10, Е14)
CREATE OR REPLACE VIEW v_appointments_full AS
SELECT a.id,
       a.starts_at,
       DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) AS ends_at,
       a.duration_min,
       a.status,
       a.patient_id,
       fn_short_name(p.last_name, p.first_name, p.middle_name) AS patient_name,
       a.worker_id,
       fn_short_name(w.last_name, w.first_name, w.middle_name) AS doctor_name,
       (SELECT GROUP_CONCAT(sv.name ORDER BY sv.name SEPARATOR ', ')
          FROM appointment_services asv
          JOIN worker_services ws ON ws.id = asv.worker_service_id
          JOIN services sv        ON sv.id = ws.service_id
         WHERE asv.appointment_id = a.id)                    AS services,
       (SELECT SUM(asv.price)
          FROM appointment_services asv
         WHERE asv.appointment_id = a.id)                    AS total_price,
       (SELECT GROUP_CONCAT(md.name ORDER BY md.name SEPARATOR ', ')
          FROM appointment_devices ad
          JOIN medical_devices md ON md.id = ad.medical_device_id
         WHERE ad.appointment_id = a.id)                     AS devices,
       mr.id                                                 AS medical_record_id
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN workers  w ON w.id = a.worker_id
LEFT JOIN medical_records mr ON mr.appointment_id = a.id;

-- 2.3. Баланс договорів: сплачено й залишок (Е12, Е13; правило БП-8)
CREATE OR REPLACE VIEW v_contract_balance AS
SELECT c.id,
       c.number,
       c.counterparty_id,
       cp.name                                   AS counterparty,
       c.direction,
       c.start_date,
       c.end_date,
       DATEDIFF(c.end_date, CURDATE())           AS days_left,
       c.amount,
       IFNULL(pd.paid, 0)                        AS paid,
       c.amount - IFNULL(pd.paid, 0)             AS remaining
FROM contracts c
JOIN counterparties cp ON cp.id = c.counterparty_id
LEFT JOIN (SELECT contract_id, SUM(amount) AS paid
             FROM transactions
            WHERE contract_id IS NOT NULL
            GROUP BY contract_id) pd ON pd.contract_id = c.id;

-- 2.4. Техніка з днями до кінця ліцензії та датою наступного ТО (Е1, Е18; правило БП-11)
CREATE OR REPLACE VIEW v_device_license AS
SELECT md.id,
       md.name,
       md.producer,
       md.serial_number,
       md.license_number,
       md.license_expires_on,
       DATEDIFF(md.license_expires_on, CURDATE())    AS days_left,
       md.status,
       md.service_phone,
       (SELECT MAX(dm.next_service_date)
          FROM device_maintenances dm
         WHERE dm.medical_device_id = md.id)         AS next_service_date,
       md.warehouse_id,
       wh.name                                       AS warehouse
FROM medical_devices md
JOIN warehouses wh ON wh.id = md.warehouse_id;


-- =====================================================================
-- 3. ТРИГЕРИ
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_check_appointment;
DROP TRIGGER IF EXISTS trg_appointments_bi;
DROP TRIGGER IF EXISTS trg_appointments_bu;
DROP TRIGGER IF EXISTS trg_appointment_services_bi;
DROP TRIGGER IF EXISTS trg_transactions_bi;
DROP TRIGGER IF EXISTS trg_transactions_bu;
DROP TRIGGER IF EXISTS trg_utilizations_bi;
DROP TRIGGER IF EXISTS trg_utilizations_bu;
DROP TRIGGER IF EXISTS trg_utilizations_ai;
DROP TRIGGER IF EXISTS trg_utilizations_ad;
DROP TRIGGER IF EXISTS trg_appointment_devices_bi;
DROP TRIGGER IF EXISTS trg_patients_bi;
DROP TRIGGER IF EXISTS trg_patients_bu;
DROP PROCEDURE IF EXISTS sp_check_patient_contract;

DELIMITER $$

-- 3.0. Спільна перевірка запису на прийом (викликається з двох тригерів нижче)
--      БП-4: лікар не звільнений, час у межах його графіка
--      БП-5: немає накладок у лікаря й у пацієнта (скасовані записи не враховуються)
CREATE PROCEDURE sp_check_appointment(
    IN p_id INT, IN p_worker INT, IN p_patient INT, IN p_start DATETIME, IN p_duration INT)
BEGIN
    DECLARE v_end DATETIME DEFAULT DATE_ADD(p_start, INTERVAL p_duration MINUTE);
    DECLARE v_blocked BOOLEAN;

    SELECT is_blocked INTO v_blocked FROM workers WHERE id = p_worker;
    IF v_blocked THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-4: лікаря звільнено, запис на прийом неможливий';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM worker_schedules s
                    WHERE s.worker_id  = p_worker
                      AND s.work_date  = DATE(p_start)
                      AND s.start_time <= TIME(p_start)
                      AND s.end_time   >= TIME(v_end)
                      AND DATE(v_end)  = DATE(p_start)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-4: час прийому поза графіком роботи лікаря';
    END IF;

    IF EXISTS (SELECT 1 FROM appointments a
                WHERE a.worker_id = p_worker
                  AND a.id <> IFNULL(p_id, 0)
                  AND a.status <> 'Відмінено'
                  AND a.starts_at < v_end
                  AND DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) > p_start) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-5: у лікаря вже є запис на цей час';
    END IF;

    IF EXISTS (SELECT 1 FROM appointments a
                WHERE a.patient_id = p_patient
                  AND a.id <> IFNULL(p_id, 0)
                  AND a.status <> 'Відмінено'
                  AND a.starts_at < v_end
                  AND DATE_ADD(a.starts_at, INTERVAL a.duration_min MINUTE) > p_start) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-5: у пацієнта вже є запис на цей час';
    END IF;
END$$

-- 3.1. Новий запис на прийом (БП-4, БП-5)
CREATE TRIGGER trg_appointments_bi
BEFORE INSERT ON appointments
FOR EACH ROW
BEGIN
    IF NEW.status <> 'Відмінено' THEN
        CALL sp_check_appointment(NULL, NEW.worker_id, NEW.patient_id, NEW.starts_at, NEW.duration_min);
    END IF;
END$$

-- 3.2. Зміна запису (БП-4, БП-5): перевіряємо лише тоді, коли змінився час, лікар,
--      пацієнт чи тривалість, або скасований запис відновлюють.
--      Зміна лише статусу («Закінчено», «Не з'явився», «Відмінено») перевірок не потребує.
CREATE TRIGGER trg_appointments_bu
BEFORE UPDATE ON appointments
FOR EACH ROW
BEGIN
    IF NEW.status <> 'Відмінено'
       AND (NEW.starts_at <> OLD.starts_at
            OR NEW.duration_min <> OLD.duration_min
            OR NEW.worker_id <> OLD.worker_id
            OR NEW.patient_id <> OLD.patient_id
            OR OLD.status = 'Відмінено') THEN
        CALL sp_check_appointment(NEW.id, NEW.worker_id, NEW.patient_id, NEW.starts_at, NEW.duration_min);
    END IF;
END$$

-- 3.3. Послуга в записі (БП-3, БП-6): лише з діючого прайс-листа того самого лікаря;
--      якщо ціну не передано, вона береться з прайс-листа й надалі не змінюється
CREATE TRIGGER trg_appointment_services_bi
BEFORE INSERT ON appointment_services
FOR EACH ROW
BEGIN
    DECLARE v_ws_worker INT;
    DECLARE v_active BOOLEAN;
    DECLARE v_price DECIMAL(10,2);
    DECLARE v_app_worker INT;

    SELECT worker_id, is_active, price INTO v_ws_worker, v_active, v_price
      FROM worker_services WHERE id = NEW.worker_service_id;
    SELECT worker_id INTO v_app_worker
      FROM appointments WHERE id = NEW.appointment_id;

    IF v_ws_worker <> v_app_worker THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-3: послуга не з прайс-листа лікаря цього запису';
    END IF;
    IF NOT v_active THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-3: послугу знято з прайс-листа лікаря';
    END IF;
    IF NEW.price IS NULL THEN
        SET NEW.price = v_price;
    END IF;
END$$

-- 3.4. Платіж за договором (БП-8): сума всіх платежів не перевищує суму договору
CREATE TRIGGER trg_transactions_bi
BEFORE INSERT ON transactions
FOR EACH ROW
BEGIN
    DECLARE v_amount DECIMAL(12,2);
    DECLARE v_paid DECIMAL(12,2);
    DECLARE v_msg VARCHAR(128);

    IF NEW.contract_id IS NOT NULL THEN
        SELECT amount INTO v_amount FROM contracts WHERE id = NEW.contract_id;
        SELECT IFNULL(SUM(amount), 0) INTO v_paid FROM transactions WHERE contract_id = NEW.contract_id;
        IF v_paid + NEW.amount > v_amount THEN
            SET v_msg = CONCAT('БП-8: перевищено суму договору, залишок до сплати ', v_amount - v_paid);
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END$$

CREATE TRIGGER trg_transactions_bu
BEFORE UPDATE ON transactions
FOR EACH ROW
BEGIN
    DECLARE v_amount DECIMAL(12,2);
    DECLARE v_paid DECIMAL(12,2);
    DECLARE v_msg VARCHAR(128);

    IF NEW.contract_id IS NOT NULL THEN
        SELECT amount INTO v_amount FROM contracts WHERE id = NEW.contract_id;
        SELECT IFNULL(SUM(amount), 0) INTO v_paid
          FROM transactions WHERE contract_id = NEW.contract_id AND id <> OLD.id;
        IF v_paid + NEW.amount > v_amount THEN
            SET v_msg = CONCAT('БП-8: перевищено суму договору, залишок до сплати ', v_amount - v_paid);
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END$$

-- 3.5. Використання матеріалів (БП-10): партія надійшла, термін не сплив, вистачає залишку
CREATE TRIGGER trg_utilizations_bi
BEFORE INSERT ON utilizations
FOR EACH ROW
BEGIN
    DECLARE v_remaining INT;
    DECLARE v_expires DATE;
    DECLARE v_status VARCHAR(20);
    DECLARE v_msg VARCHAR(128);

    SELECT remaining_quantity, expiration_date, status
      INTO v_remaining, v_expires, v_status
      FROM stock_batches WHERE id = NEW.stock_batch_id
       FOR UPDATE;                      -- блокуємо партію до кінця транзакції

    IF v_status = 'В дорозі' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-10: партія ще не надійшла на склад';
    END IF;
    IF NEW.used_on > v_expires THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-10: термін придатності партії сплив';
    END IF;
    IF NEW.quantity > v_remaining THEN
        SET v_msg = CONCAT('БП-10: недостатньо залишку в партії, доступно ', v_remaining);
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
END$$

-- Кількість і партію в записі про використання не змінюють: запис видаляють і додають заново
CREATE TRIGGER trg_utilizations_bu
BEFORE UPDATE ON utilizations
FOR EACH ROW
BEGIN
    IF NEW.quantity <> OLD.quantity OR NEW.stock_batch_id <> OLD.stock_batch_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Змінювати кількість не можна: видаліть запис і додайте новий';
    END IF;
END$$

-- Після використання залишок партії зменшується; коли він стає 0 — статус «Закінчилась».
-- (У MySQL присвоєння в SET виконуються зліва направо, тому status бачить уже новий залишок.)
CREATE TRIGGER trg_utilizations_ai
AFTER INSERT ON utilizations
FOR EACH ROW
BEGIN
    UPDATE stock_batches
       SET remaining_quantity = remaining_quantity - NEW.quantity,
           status = IF(remaining_quantity = 0, 'Закінчилась', status)
     WHERE id = NEW.stock_batch_id;
END$$

-- Видалення помилкового запису повертає кількість у партію
CREATE TRIGGER trg_utilizations_ad
AFTER DELETE ON utilizations
FOR EACH ROW
BEGIN
    UPDATE stock_batches
       SET remaining_quantity = remaining_quantity + OLD.quantity,
           status = IF(status = 'Закінчилась', 'В наявності', status)
     WHERE id = OLD.stock_batch_id;
END$$

-- 3.6. Техніка на прийомі (БП-11): ліцензія діє на дату прийому, техніка справна
CREATE TRIGGER trg_appointment_devices_bi
BEFORE INSERT ON appointment_devices
FOR EACH ROW
BEGIN
    DECLARE v_expires DATE;
    DECLARE v_status VARCHAR(20);
    DECLARE v_day DATE;

    SELECT license_expires_on, status INTO v_expires, v_status
      FROM medical_devices WHERE id = NEW.medical_device_id;
    SELECT DATE(starts_at) INTO v_day
      FROM appointments WHERE id = NEW.appointment_id;

    IF v_expires < v_day THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-11: ліцензія на техніку прострочена';
    END IF;
    IF v_status <> 'Працює' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-11: техніка несправна або на обслуговуванні';
    END IF;
END$$

-- 3.7. Корпоративний клієнт (БП-15): пацієнт типу «Корпоративний клієнт» прив'язаний до
--      договору на надходження (direction = 'Дохід'); у пацієнтів інших типів договору немає
CREATE PROCEDURE sp_check_patient_contract(IN p_type INT, IN p_contract INT)
BEGIN
    DECLARE v_type_name VARCHAR(25);
    DECLARE v_direction VARCHAR(10);

    SELECT name INTO v_type_name FROM patient_types WHERE id = p_type;

    IF v_type_name = 'Корпоративний клієнт' THEN
        IF p_contract IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-15: для корпоративного клієнта потрібен договір';
        END IF;
        SELECT direction INTO v_direction FROM contracts WHERE id = p_contract;
        IF v_direction <> 'Дохід' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-15: договір корпоративного клієнта має бути договором на надходження';
        END IF;
    ELSEIF p_contract IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'БП-15: договір вказується лише для корпоративного клієнта';
    END IF;
END$$

CREATE TRIGGER trg_patients_bi
BEFORE INSERT ON patients
FOR EACH ROW
BEGIN
    CALL sp_check_patient_contract(NEW.patient_type_id, NEW.contract_id);
END$$

-- Перевірка лише тоді, коли змінився тип пацієнта або договір (<=> — порівняння з урахуванням NULL)
CREATE TRIGGER trg_patients_bu
BEFORE UPDATE ON patients
FOR EACH ROW
BEGIN
    IF NOT (NEW.patient_type_id <=> OLD.patient_type_id) OR NOT (NEW.contract_id <=> OLD.contract_id) THEN
        CALL sp_check_patient_contract(NEW.patient_type_id, NEW.contract_id);
    END IF;
END$$

DELIMITER ;


-- =====================================================================
-- 4. ЗБЕРЕЖЕНІ ПРОЦЕДУРИ
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_book_appointment;
DROP PROCEDURE IF EXISTS sp_create_medical_record;
DROP PROCEDURE IF EXISTS sp_dismiss_worker;
DROP PROCEDURE IF EXISTS sp_patients_page;

DELIMITER $$

-- 4.1. Оформлення запису на прийом (Е8): запис + послуга з ціною з прайсу в одній транзакції.
--      Ціну й тривалість процедура бере з довідників (worker_services.price, services.duration_min),
--      а не від клієнта, тому довільну тривалість прийому передати не можна.
--      Будь-яка помилка (зокрема від тригерів БП-3…БП-5) скасовує все — частково
--      збереженого запису не буває. FOR UPDATE на рядку лікаря не дає двом реєстраторам
--      одночасно зайняти той самий час.
CREATE PROCEDURE sp_book_appointment(
    IN  p_patient        INT,
    IN  p_worker_service INT,
    IN  p_start          DATETIME,
    OUT p_appointment    INT)
BEGIN
    DECLARE v_worker INT;
    DECLARE v_price DECIMAL(10,2);
    DECLARE v_duration INT;
    DECLARE v_lock INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_appointment = NULL;
        RESIGNAL;                         -- передаємо помилку далі (у застосунок)
    END;

    START TRANSACTION;

    SELECT ws.worker_id, ws.price, sv.duration_min INTO v_worker, v_price, v_duration
      FROM worker_services ws
      JOIN services sv ON sv.id = ws.service_id
     WHERE ws.id = p_worker_service AND ws.is_active = TRUE;

    IF v_worker IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Позицію прайс-листа не знайдено або її знято';
    END IF;

    SELECT id INTO v_lock FROM workers WHERE id = v_worker FOR UPDATE;

    INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min, status)
    VALUES (p_patient, v_worker, p_start, v_duration, 'Заплановано');
    SET p_appointment = LAST_INSERT_ID();

    INSERT INTO appointment_services (appointment_id, worker_service_id, price)
    VALUES (p_appointment, p_worker_service, v_price);   -- ціна фіксується (БП-6)

    COMMIT;
END$$

-- 4.2. Створення медичного запису (Е4): медзапис, діагноз, лікування, аналіз, лікарняний
--      і зміна статусу прийому — все або нічого. Необов'язкові параметри можна передати NULL.
CREATE PROCEDURE sp_create_medical_record(
    IN  p_appointment    INT,
    IN  p_diagnosis      INT,
    IN  p_treatment_type INT,
    IN  p_treatment_text VARCHAR(100),
    IN  p_analysis       INT,
    IN  p_sick_start     DATE,
    IN  p_sick_end       DATE,
    OUT p_record         INT)
BEGIN
    DECLARE v_status VARCHAR(20);
    DECLARE v_day DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_record = NULL;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT status, DATE(starts_at) INTO v_status, v_day
      FROM appointments WHERE id = p_appointment FOR UPDATE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Прийом не знайдено';
    END IF;
    IF v_status = 'Відмінено' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Прийом скасовано: медичний запис створити не можна';
    END IF;

    INSERT INTO medical_records (appointment_id, record_date) VALUES (p_appointment, v_day);
    SET p_record = LAST_INSERT_ID();

    IF p_diagnosis IS NOT NULL THEN
        INSERT INTO medical_record_diagnoses (medical_record_id, diagnosis_id)
        VALUES (p_record, p_diagnosis);
    END IF;
    IF p_treatment_type IS NOT NULL THEN
        INSERT INTO medical_record_treatments (medical_record_id, treatment_type_id, description)
        VALUES (p_record, p_treatment_type, p_treatment_text);
    END IF;
    IF p_analysis IS NOT NULL THEN
        INSERT INTO medical_record_analyses (medical_record_id, analysis_id, result)
        VALUES (p_record, p_analysis, NULL);              -- результат внесуть пізніше (Е20)
    END IF;
    IF p_sick_start IS NOT NULL THEN
        INSERT INTO sick_leaves (medical_record_id, start_date, end_date)
        VALUES (p_record, p_sick_start, p_sick_end);
    END IF;

    UPDATE appointments SET status = 'Закінчено' WHERE id = p_appointment;

    COMMIT;
END$$

-- 4.3. Звільнення працівника (Е6, Е9; БП-2): блокування облікового запису, зняття послуг
--      з прайсу й скасування майбутніх записів. Повертає кількість скасованих записів.
CREATE PROCEDURE sp_dismiss_worker(IN p_worker INT, OUT p_cancelled INT)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    UPDATE workers SET is_blocked = TRUE WHERE id = p_worker;
    UPDATE worker_services SET is_active = FALSE WHERE worker_id = p_worker;
    UPDATE appointments
       SET status = 'Відмінено'
     WHERE worker_id = p_worker AND status = 'Заплановано' AND starts_at > NOW();
    SET p_cancelled = ROW_COUNT();

    COMMIT;
END$$

-- 4.4. Сторінка списку пацієнтів (Е2). У звичайному запиті LIMIT/OFFSET приймають лише
--      числа, а в процедурі — змінні, тож номер сторінки можна передати параметром.
CREATE PROCEDURE sp_patients_page(IN p_search VARCHAR(100), IN p_page INT, IN p_size INT)
BEGIN
    DECLARE v_offset INT DEFAULT (GREATEST(p_page, 1) - 1) * p_size;

    SELECT id                                   AS `№`,
           full_name                            AS `ПІБ`,
           phone                                AS `Телефон`,
           DATE_FORMAT(birth_date, '%d.%m.%Y')  AS `Дата народж.`,
           LEFT(gender, 1)                      AS `Стать`,
           patient_type                         AS `Тип`,
           IFNULL(family_doctor, '—')           AS `Сімейний лікар`,
           IF(is_active, 'Активний', 'Архів')   AS `Статус`
      FROM v_patients_list
     WHERE is_active = TRUE
       AND (p_search IS NULL OR full_name LIKE CONCAT('%', p_search, '%'))
     ORDER BY last_name, full_name
     LIMIT p_size OFFSET v_offset;

    SELECT COUNT(*) AS `Усього`, CEIL(COUNT(*) / p_size) AS `Сторінок`
      FROM v_patients_list
     WHERE is_active = TRUE
       AND (p_search IS NULL OR full_name LIKE CONCAT('%', p_search, '%'));
END$$

DELIMITER ;

-- Приклади виклику:
--   CALL sp_patients_page(NULL, 2, 14);                               -- друга сторінка
--   CALL sp_book_appointment(23, 1, '2026-12-01 10:00:00', @new); SELECT @new;   -- 30 хв береться з послуги
--   CALL sp_create_medical_record(57, 4, 1, 'Суматриптан 50 мг', NULL, NULL, NULL, @rec);
--   CALL sp_dismiss_worker(9, @cancelled); SELECT @cancelled;


-- =====================================================================
-- 5. ІНДЕКСИ: ПЕРЕВІРКА ЕФЕКТИВНОСТІ (EXPLAIN)
-- Індекси створено в 01_schema.sql (таблиця 3.31). Тут — порівняння плану виконання
-- того самого запиту без індексу (IGNORE INDEX) і з ним. Результати — у підрозділ 4.4.
-- =====================================================================

-- 5.1. Розклад лікаря на день (Е8, Е10, перевірка накладок у тригері БП-5)
-- без індексу: очікується type = ALL (перегляд усієї таблиці), rows ≈ кількість записів
EXPLAIN
SELECT id, starts_at, duration_min
  FROM appointments IGNORE INDEX (ix_appointments_worker_starts)
 WHERE worker_id = 6
   AND starts_at >= '2026-11-30' AND starts_at < '2026-12-01';

-- з індексом: очікується type = range, key = ix_appointments_worker_starts, rows ≈ 2
EXPLAIN
SELECT id, starts_at, duration_min
  FROM appointments
 WHERE worker_id = 6
   AND starts_at >= '2026-11-30' AND starts_at < '2026-12-01';

-- 5.2. Звіт за період (Е7)
EXPLAIN
SELECT transaction_type, SUM(amount)
  FROM transactions IGNORE INDEX (ix_transactions_date)
 WHERE transaction_date BETWEEN '2026-11-01' AND '2026-11-30'
 GROUP BY transaction_type;

EXPLAIN
SELECT transaction_type, SUM(amount)
  FROM transactions
 WHERE transaction_date BETWEEN '2026-11-01' AND '2026-11-30'
 GROUP BY transaction_type;

-- 5.3. Пошук пацієнта за початком прізвища (Е2): LIKE 'Ков%' використовує індекс,
--      а LIKE '%Ков%' (пошук у середині рядка) — ні; це видно в колонці key
EXPLAIN SELECT id, last_name, first_name FROM patients WHERE last_name LIKE 'Ков%';
EXPLAIN SELECT id, last_name, first_name FROM patients WHERE last_name LIKE '%ков%';

-- Примітка: на тестових даних (десятки рядків) оптимізатор іноді обирає повний перегляд
-- навіть за наявності індексу — для маленьких таблиць це дешевше. Різниця в колонках
-- type/key/rows показує, як запит поводитиметься на реальних обсягах.


-- =====================================================================
-- 6. АВТОМАТИЧНІ ТЕСТИ (підрозділ 4.5)
-- Процедура перевіряє бізнес-правила: виконує дозволені й заборонені дії, перехоплює
-- помилки й видає таблицю результатів. Усі дані, змінені успішними тестами, вона
-- прибирає, тож база після тестів така сама, як до них.
-- Запуск:  CALL sp_run_tests();
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_run_tests;

DELIMITER $$
CREATE PROCEDURE sp_run_tests()
BEGIN
    DECLARE v_err BOOLEAN DEFAULT FALSE;
    DECLARE v_msg VARCHAR(255);
    DECLARE v_id INT;
    DECLARE v_num INT;
    DECLARE v_num2 INT;
    DECLARE v_price DECIMAL(10,2);

    -- MEMORY-таблиця не залежить від транзакцій: результати не зникнуть після ROLLBACK у процедурах
    DROP TEMPORARY TABLE IF EXISTS test_results;
    CREATE TEMPORARY TABLE test_results (
        n        INT,
        rule_id  VARCHAR(10),
        check_   VARCHAR(255),
        expected VARCHAR(40),
        actual   VARCHAR(255),
        verdict  VARCHAR(20)
    ) ENGINE = MEMORY;

    -- ---------- Т1. БП-5: накладка в лікаря ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min)
        VALUES (1, 6, '2026-11-30 09:10:00', 30);       -- у Кравчука прийом 09:00–09:40
    END;
    INSERT INTO test_results VALUES (1, 'БП-5', 'Запис до лікаря на зайнятий час (30.11 09:10, Кравчук)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т2. БП-5: накладка в пацієнта ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min)
        VALUES (15, 4, '2026-11-30 09:00:00', 30);      -- пацієнт №15 о 09:00 уже в Кравчука
    END;
    INSERT INTO test_results VALUES (2, 'БП-5', 'Пацієнт одночасно в двох лікарів (30.11 09:00)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т3. БП-4: звільнений лікар ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min)
        VALUES (1, 13, '2026-12-02 09:00:00', 30);      -- Гнатюк С. В. звільнений
    END;
    INSERT INTO test_results VALUES (3, 'БП-4', 'Запис до звільненого лікаря (Гнатюк)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т4. БП-4: поза графіком ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointments (patient_id, worker_id, starts_at, duration_min)
        VALUES (1, 4, '2026-12-01 18:00:00', 30);       -- зміна Шевченка 08:00–14:00
    END;
    INSERT INTO test_results VALUES (4, 'БП-4', 'Запис поза графіком лікаря (01.12 18:00, Шевченко)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т5. БП-3: послуга з прайсу іншого лікаря ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointment_services (appointment_id, worker_service_id, price)
        VALUES (45, 4, 700.00);          -- прийом №45 у Шевченка, позиція №4 — прайс Бондаренко
    END;
    INSERT INTO test_results VALUES (5, 'БП-3', 'Додати до прийому послугу з прайсу іншого лікаря',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т6. БП-3: послуга, знята з прайсу ----------
    SELECT MIN(id) INTO v_id FROM appointments WHERE worker_id = 13;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointment_services (appointment_id, worker_service_id, price)
        VALUES (v_id, 20, 250.00);       -- позиція №20 (Гнатюк, перев'язка) неактивна
    END;
    INSERT INTO test_results VALUES (6, 'БП-3', 'Додати послугу, яку знято з прайс-листа',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т7. БП-8: переплата за договором ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO transactions (transaction_type, amount, transaction_date, purpose, contract_id)
        VALUES ('Витрата', 1.00, '2026-11-27', 'Тест: переплата', 1);   -- договір №1 сплачено повністю
    END;
    INSERT INTO test_results VALUES (7, 'БП-8', 'Платіж понад суму договору (№Л-01/2025)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т8. БП-8: дозволений платіж ----------
    SET v_id = NULL;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO transactions (transaction_type, amount, transaction_date, purpose, contract_id)
        VALUES ('Дохід', 10000.00, '2026-11-27', 'Тест: платіж за договором', 8);
        SET v_id = IF(v_err, NULL, LAST_INSERT_ID());   -- без помилки — id нового рядка
    END;
    INSERT INTO test_results VALUES (8, 'БП-8', 'Платіж у межах суми договору (№К-02/2026, 10 000)',
        'успіх', IFNULL(v_msg, CONCAT('створено транзакцію №', v_id)), IF(v_err, 'НЕ ПРОЙДЕНО', 'ПРОЙДЕНО'));
    DELETE FROM transactions WHERE id = v_id;          -- прибираємо тестовий платіж

    -- ---------- Т9. CHECK: транзакція і з прийомом, і з договором ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO transactions (transaction_type, amount, transaction_date, purpose, appointment_id, contract_id)
        VALUES ('Дохід', 100.00, '2026-11-27', 'Тест: два джерела', 45, 7);
    END;
    INSERT INTO test_results VALUES (9, 'БП-8', 'Транзакція одночасно з прийомом і договором (CHECK)',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т10. БП-10: більше, ніж є в партії ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO utilizations (stock_batch_id, appointment_id, worker_id, quantity, used_on)
        VALUES (6, NULL, 8, 100, '2026-11-27');          -- у партії №6 лише 14 од.
    END;
    INSERT INTO test_results VALUES (10, 'БП-10', 'Використати 100 од. з партії, де залишок 14',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т11. БП-10: прострочена партія ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO utilizations (stock_batch_id, appointment_id, worker_id, quantity, used_on)
        VALUES (9, NULL, 10, 1, '2026-11-27');           -- партія №9 придатна до 10.11.2026
    END;
    INSERT INTO test_results VALUES (11, 'БП-10', 'Використати матеріал із простроченої партії',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т12. БП-10: партія ще в дорозі ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO utilizations (stock_batch_id, appointment_id, worker_id, quantity, used_on)
        VALUES (12, NULL, 10, 1, '2026-11-27');          -- партія №12 «В дорозі»
    END;
    INSERT INTO test_results VALUES (12, 'БП-10', 'Використати матеріал із партії, що ще не надійшла',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т13. БП-10: коректне використання зменшує залишок, видалення — повертає ----------
    SELECT remaining_quantity INTO v_num FROM stock_batches WHERE id = 1;
    SET v_id = NULL;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO utilizations (stock_batch_id, appointment_id, worker_id, quantity, used_on)
        VALUES (1, NULL, 10, 5, '2026-11-27');
        SET v_id = IF(v_err, NULL, LAST_INSERT_ID());   -- без помилки — id нового рядка
    END;
    SELECT remaining_quantity INTO v_num2 FROM stock_batches WHERE id = 1;
    INSERT INTO test_results VALUES (13, 'БП-10', 'Використати 5 шприців: залишок партії №1 зменшується',
        CONCAT(v_num, ' → ', v_num - 5), CONCAT(v_num, ' → ', v_num2),
        IF(NOT v_err AND v_num2 = v_num - 5, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));
    DELETE FROM utilizations WHERE id = v_id;
    SELECT remaining_quantity INTO v_num2 FROM stock_batches WHERE id = 1;
    INSERT INTO test_results VALUES (14, 'БП-10', 'Видалити запис про використання: кількість повертається',
        CAST(v_num AS CHAR), CAST(v_num2 AS CHAR), IF(v_num2 = v_num, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т15. БП-11: техніка з простроченою ліцензією ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO appointment_devices (appointment_id, medical_device_id)
        VALUES (61, 5);                                  -- ліцензія автоклава сплила 01.11.2026
    END;
    INSERT INTO test_results VALUES (15, 'БП-11', 'Використати на прийомі техніку з простроченою ліцензією',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т16. Процедура оформлення запису (Е8): успіх і фіксація ціни ----------
    SET v_id = NULL;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        CALL sp_book_appointment(23, 1, '2026-12-01 10:00:00', v_id);
    END;
    SELECT SUM(price) INTO v_price FROM appointment_services WHERE appointment_id = v_id;
    SELECT duration_min INTO v_num FROM appointments WHERE id = v_id;
    INSERT INTO test_results VALUES (16, 'БП-4, БП-6', 'sp_book_appointment: ціна й тривалість з довідників',
        'успіх, 500.00, 30 хв', IFNULL(v_msg, CONCAT('запис №', v_id, ', ціна ', v_price, ', ', v_num, ' хв')),
        IF(NOT v_err AND v_price = 500.00 AND v_num = 30, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т17. Процедура оформлення: зайнятий час → ROLLBACK без часткових даних ----------
    SELECT COUNT(*) INTO v_num FROM appointments;
    SELECT COUNT(*) INTO v_num2 FROM appointment_services;
    BEGIN
        DECLARE v_dummy INT;
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        CALL sp_book_appointment(1, 1, '2026-12-01 10:00:00', v_dummy);   -- той самий час
    END;
    INSERT INTO test_results VALUES (17, 'БП-5', 'sp_book_appointment на зайнятий час: усе скасовано',
        'помилка, 0 нових рядків',
        CONCAT(IFNULL(v_msg, 'виконано без помилки'), '; нових рядків: ',
               (SELECT COUNT(*) FROM appointments) - v_num + (SELECT COUNT(*) FROM appointment_services) - v_num2),
        IF(v_err AND (SELECT COUNT(*) FROM appointments) = v_num
                 AND (SELECT COUNT(*) FROM appointment_services) = v_num2, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));
    DELETE FROM appointment_services WHERE appointment_id = v_id;
    DELETE FROM appointments WHERE id = v_id;

    -- ---------- Т18. Процедура медзапису (Е4): скасований прийом ----------
    BEGIN
        DECLARE v_dummy INT;
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        CALL sp_create_medical_record(52, 5, NULL, NULL, NULL, NULL, NULL, v_dummy);   -- прийом №52 скасовано
    END;
    INSERT INTO test_results VALUES (18, 'БП-7', 'Медичний запис для скасованого прийому',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т19. Процедура медзапису: успіх ----------
    SET v_id = NULL;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        CALL sp_create_medical_record(57, 4, 1, 'Тест: суматриптан 50 мг', NULL, NULL, NULL, v_id);
    END;
    SELECT COUNT(*) INTO v_num FROM medical_record_diagnoses WHERE medical_record_id = v_id;
    SELECT COUNT(*) INTO v_num2 FROM appointments WHERE id = 57 AND status = 'Закінчено';
    INSERT INTO test_results VALUES (19, 'БП-7', 'sp_create_medical_record: запис, діагноз, статус прийому',
        'успіх', IFNULL(v_msg, CONCAT('медзапис №', v_id, ', діагнозів: ', v_num, ', прийом закінчено: ', v_num2)),
        IF(NOT v_err AND v_num = 1 AND v_num2 = 1, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));
    DELETE FROM medical_record_treatments WHERE medical_record_id = v_id;
    DELETE FROM medical_record_diagnoses  WHERE medical_record_id = v_id;
    DELETE FROM medical_records WHERE id = v_id;
    UPDATE appointments SET status = 'Заплановано' WHERE id = 57;

    -- ---------- Т20. Цілісність: видалення пацієнта, на якого посилаються прийоми (FK RESTRICT) ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        DELETE FROM patients WHERE id = 11;
    END;
    INSERT INTO test_results VALUES (20, 'БП-2', 'Видалити пацієнта з історією прийомів (Тимошенко)',
        'помилка FK', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т21. Цілісність: неправильний формат телефону (CHECK) ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO patients (last_name, first_name, middle_name, gender, birth_date, phone, patient_type_id)
        VALUES ('Тест', 'Тест', 'Тестович', 'Чоловік', '1990-01-01', '0501234567', 1);
    END;
    INSERT INTO test_results VALUES (21, 'БП-1', 'Додати пацієнта з телефоном не у форматі +380XXXXXXXXX',
        'помилка CHECK', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    -- ---------- Т22. Граничний випадок: пацієнт без по батькові (іноземець) ----------
    SET v_id = NULL;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO patients (last_name, first_name, middle_name, gender, birth_date, phone, patient_type_id)
        VALUES ('Сміт', 'Джон', NULL, 'Чоловік', '1985-07-02', '+380671234500', 1);
        SET v_id = IF(v_err, NULL, LAST_INSERT_ID());
    END;
    SET v_msg = IFNULL(v_msg, (SELECT fn_short_name(last_name, first_name, middle_name) FROM patients WHERE id = v_id));
    INSERT INTO test_results VALUES (22, 'БП-1', 'Додати пацієнта без по батькові (middle_name = NULL)',
        'успіх, «Сміт Д.»', v_msg, IF(NOT v_err AND v_msg = 'Сміт Д.', 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));
    DELETE FROM patients WHERE id = v_id;

    -- ---------- Т23. БП-15: корпоративний клієнт без договору ----------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT; SET v_err = TRUE; END;
        SET v_err = FALSE, v_msg = NULL;
        INSERT INTO patients (last_name, first_name, middle_name, gender, birth_date, phone, patient_type_id, contract_id)
        VALUES ('Тест', 'Тест', 'Тестович', 'Чоловік', '1990-01-01', '+380501234567', 4, NULL);
    END;
    INSERT INTO test_results VALUES (23, 'БП-15', 'Додати корпоративного клієнта без договору',
        'помилка', IFNULL(v_msg, 'виконано без помилки'), IF(v_err, 'ПРОЙДЕНО', 'НЕ ПРОЙДЕНО'));

    SELECT n          AS `№`,
           rule_id    AS `Правило`,
           check_     AS `Перевірка`,
           expected   AS `Очікувано`,
           actual     AS `Отримано`,
           verdict    AS `Результат`
      FROM test_results
     ORDER BY n;

    DROP TEMPORARY TABLE IF EXISTS test_results;
END$$
DELIMITER ;

-- Запустити тести:
CALL sp_run_tests();


-- =====================================================================
-- 7. РОЛІ ТА КОРИСТУВАЧІ БД (підрозділ 3.6, таблиця 3.32)
-- Ролі й користувачі існують на рівні сервера, тому не видаляються разом із БД —
-- спершу прибираємо старі, щоб скрипт можна було запускати повторно.
-- Паролі нижче — приклад; перед реальним використанням замініть їх.
-- =====================================================================

DROP USER IF EXISTS 'app_admin'@'localhost', 'app_head'@'localhost', 'app_registrar'@'localhost',
                    'app_doctor'@'localhost', 'app_nurse'@'localhost', 'app_accountant'@'localhost',
                    'app_backup'@'localhost';
DROP ROLE IF EXISTS r_head, r_registrar, r_doctor, r_nurse, r_accountant;

CREATE ROLE r_head, r_registrar, r_doctor, r_nurse, r_accountant;

-- 7.1. Начальник: повний доступ до даних і процедур
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON medical_centre.* TO r_head;

-- 7.2. Реєстратор: пацієнти (без деактивації) і записи на прийом
GRANT SELECT, INSERT ON medical_centre.patients TO r_registrar;
GRANT UPDATE (last_name, first_name, middle_name, gender, birth_date, phone, patient_type_id, family_doctor_id, contract_id)
      ON medical_centre.patients TO r_registrar;
GRANT SELECT (id, number, counterparty_id, direction, start_date, end_date)
      ON medical_centre.contracts TO r_registrar;          -- вибір договору для корпоративного клієнта
GRANT SELECT, INSERT, UPDATE ON medical_centre.appointments TO r_registrar;
GRANT SELECT, INSERT, DELETE ON medical_centre.appointment_services TO r_registrar;
GRANT SELECT ON medical_centre.patient_types    TO r_registrar;
GRANT SELECT ON medical_centre.services         TO r_registrar;
GRANT SELECT ON medical_centre.worker_services  TO r_registrar;
GRANT SELECT ON medical_centre.worker_schedules TO r_registrar;
GRANT SELECT ON medical_centre.specialities     TO r_registrar;
GRANT SELECT (id, last_name, first_name, middle_name, speciality_id, is_blocked)
      ON medical_centre.workers TO r_registrar;
GRANT SELECT ON medical_centre.v_patients_list     TO r_registrar;
GRANT SELECT ON medical_centre.v_appointments_full TO r_registrar;
GRANT EXECUTE ON PROCEDURE medical_centre.sp_book_appointment TO r_registrar;
GRANT EXECUTE ON PROCEDURE medical_centre.sp_patients_page    TO r_registrar;

-- 7.3. Лікар: перегляд пацієнтів і записів, робота з медичними таблицями
GRANT SELECT ON medical_centre.patients             TO r_doctor;
GRANT SELECT ON medical_centre.appointments         TO r_doctor;
GRANT UPDATE (status) ON medical_centre.appointments TO r_doctor;
GRANT SELECT ON medical_centre.appointment_services TO r_doctor;
GRANT SELECT ON medical_centre.worker_services      TO r_doctor;
GRANT SELECT ON medical_centre.worker_schedules     TO r_doctor;
GRANT SELECT (id, last_name, first_name, middle_name, speciality_id)
      ON medical_centre.workers TO r_doctor;
GRANT SELECT ON medical_centre.patient_types   TO r_doctor;
GRANT SELECT ON medical_centre.services        TO r_doctor;
GRANT SELECT ON medical_centre.specialities    TO r_doctor;
GRANT SELECT ON medical_centre.diagnoses       TO r_doctor;
GRANT SELECT ON medical_centre.analyses        TO r_doctor;
GRANT SELECT ON medical_centre.treatment_types TO r_doctor;
GRANT SELECT ON medical_centre.counterparties  TO r_doctor;
GRANT SELECT ON medical_centre.consumables     TO r_doctor;
GRANT SELECT ON medical_centre.warehouses      TO r_doctor;
GRANT SELECT ON medical_centre.stock_batches   TO r_doctor;
GRANT SELECT ON medical_centre.medical_devices TO r_doctor;
GRANT SELECT, INSERT, UPDATE ON medical_centre.medical_records           TO r_doctor;
GRANT SELECT, INSERT, UPDATE ON medical_centre.medical_record_diagnoses  TO r_doctor;
GRANT SELECT, INSERT, UPDATE ON medical_centre.medical_record_analyses   TO r_doctor;
GRANT SELECT, INSERT, UPDATE ON medical_centre.medical_record_treatments TO r_doctor;
GRANT SELECT, INSERT, UPDATE ON medical_centre.sick_leaves               TO r_doctor;
GRANT INSERT ON medical_centre.utilizations        TO r_doctor;
GRANT INSERT ON medical_centre.appointment_devices TO r_doctor;
GRANT SELECT ON medical_centre.v_patients_list     TO r_doctor;
GRANT SELECT ON medical_centre.v_appointments_full TO r_doctor;
GRANT SELECT ON medical_centre.v_device_license    TO r_doctor;
GRANT EXECUTE ON PROCEDURE medical_centre.sp_create_medical_record TO r_doctor;

-- 7.4. Медична сестра: перегляд медичних даних, внесення результатів аналізів, використання матеріалів
GRANT SELECT ON medical_centre.patients                  TO r_nurse;
GRANT SELECT ON medical_centre.appointments              TO r_nurse;
GRANT SELECT ON medical_centre.worker_schedules          TO r_nurse;
GRANT SELECT (id, last_name, first_name, middle_name)
      ON medical_centre.workers TO r_nurse;
GRANT SELECT ON medical_centre.medical_records           TO r_nurse;
GRANT SELECT ON medical_centre.medical_record_diagnoses  TO r_nurse;
GRANT SELECT ON medical_centre.medical_record_analyses   TO r_nurse;
GRANT UPDATE (result) ON medical_centre.medical_record_analyses TO r_nurse;
GRANT SELECT ON medical_centre.medical_record_treatments TO r_nurse;
GRANT SELECT ON medical_centre.sick_leaves               TO r_nurse;
GRANT SELECT ON medical_centre.patient_types   TO r_nurse;
GRANT SELECT ON medical_centre.diagnoses       TO r_nurse;
GRANT SELECT ON medical_centre.analyses        TO r_nurse;
GRANT SELECT ON medical_centre.treatment_types TO r_nurse;
GRANT SELECT ON medical_centre.counterparties  TO r_nurse;
GRANT SELECT ON medical_centre.consumables     TO r_nurse;
GRANT SELECT ON medical_centre.warehouses      TO r_nurse;
GRANT SELECT ON medical_centre.stock_batches   TO r_nurse;
GRANT INSERT ON medical_centre.utilizations    TO r_nurse;
GRANT SELECT ON medical_centre.v_patients_list TO r_nurse;

-- 7.5. Бухгалтер: фінанси; пацієнти й працівники — лише ПІБ; без доступу до медичних таблиць
GRANT SELECT, INSERT, UPDATE ON medical_centre.counterparties TO r_accountant;
GRANT SELECT, INSERT, UPDATE ON medical_centre.contracts      TO r_accountant;
GRANT SELECT, INSERT, UPDATE ON medical_centre.transactions   TO r_accountant;
GRANT SELECT ON medical_centre.appointments         TO r_accountant;
GRANT SELECT ON medical_centre.appointment_services TO r_accountant;
GRANT SELECT ON medical_centre.worker_services      TO r_accountant;
GRANT SELECT ON medical_centre.services             TO r_accountant;
GRANT SELECT ON medical_centre.stock_batches        TO r_accountant;
GRANT SELECT ON medical_centre.consumables          TO r_accountant;
GRANT SELECT ON medical_centre.utilizations         TO r_accountant;
GRANT SELECT ON medical_centre.medical_devices      TO r_accountant;
GRANT SELECT ON medical_centre.device_maintenances  TO r_accountant;
GRANT SELECT (id, last_name, first_name, middle_name) ON medical_centre.patients TO r_accountant;
GRANT SELECT (id, last_name, first_name, middle_name) ON medical_centre.workers  TO r_accountant;
GRANT SELECT ON medical_centre.v_contract_balance TO r_accountant;
GRANT SELECT ON medical_centre.v_device_license   TO r_accountant;

-- 7.6. Облікові записи MySQL (доступ лише з сервера застосунку — 'localhost')
CREATE USER 'app_admin'@'localhost'      IDENTIFIED BY 'Admin_Med_2026!';
CREATE USER 'app_head'@'localhost'       IDENTIFIED BY 'Head_Med_2026!';
CREATE USER 'app_registrar'@'localhost'  IDENTIFIED BY 'Reg_Med_2026!';
CREATE USER 'app_doctor'@'localhost'     IDENTIFIED BY 'Doc_Med_2026!';
CREATE USER 'app_nurse'@'localhost'      IDENTIFIED BY 'Nurse_Med_2026!';
CREATE USER 'app_accountant'@'localhost' IDENTIFIED BY 'Acc_Med_2026!';
CREATE USER 'app_backup'@'localhost'     IDENTIFIED BY 'Backup_Med_2026!';

GRANT ALL PRIVILEGES ON medical_centre.* TO 'app_admin'@'localhost';

GRANT r_head       TO 'app_head'@'localhost';
GRANT r_registrar  TO 'app_registrar'@'localhost';
GRANT r_doctor     TO 'app_doctor'@'localhost';
GRANT r_nurse      TO 'app_nurse'@'localhost';
GRANT r_accountant TO 'app_accountant'@'localhost';

SET DEFAULT ROLE r_head       TO 'app_head'@'localhost';
SET DEFAULT ROLE r_registrar  TO 'app_registrar'@'localhost';
SET DEFAULT ROLE r_doctor     TO 'app_doctor'@'localhost';
SET DEFAULT ROLE r_nurse      TO 'app_nurse'@'localhost';
SET DEFAULT ROLE r_accountant TO 'app_accountant'@'localhost';

-- Резервне копіювання (mysqldump): читання, представлення, тригери, події, блокування таблиць
GRANT SELECT, SHOW VIEW, TRIGGER, EVENT, LOCK TABLES ON medical_centre.* TO 'app_backup'@'localhost';
GRANT SHOW_ROUTINE ON *.* TO 'app_backup'@'localhost';    -- MySQL 8.0.20+; на старіших версіях рядок прибрати

-- Функції форматування потрібні ролям, що читають представлення й запити екранів
GRANT EXECUTE ON FUNCTION medical_centre.fn_short_name TO r_registrar, r_doctor, r_nurse, r_accountant;
GRANT EXECUTE ON FUNCTION medical_centre.fn_money      TO r_registrar, r_doctor, r_nurse, r_accountant;

-- Перевірка привілеїв:
--   SHOW GRANTS FOR 'app_accountant'@'localhost' USING r_accountant;
-- Ручна перевірка обмеження: підключіться у Workbench як app_accountant і виконайте
--   SELECT * FROM medical_centre.medical_records;
-- Очікувано: Error 1142 — SELECT command denied (бухгалтер не має доступу до медичних даних, БП-13).
