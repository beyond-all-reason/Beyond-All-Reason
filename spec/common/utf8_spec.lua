local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local utf8 = SpecEnv.include(SpecEnv.new(), "common/luaUtilities/utf8.lua")

describe("common.utf8", function()
	describe("upper", function()
		for language, sample in pairs({
			English = { "Settings 1v1", "SETTINGS 1V1" },
			German = { "Plünderer übernächste Größe", "PLÜNDERER ÜBERNÄCHSTE GRÖßE" },
			French = { "Paramètres, cœur, français, Ça, L'Haÿ", "PARAMÈTRES, CŒUR, FRANÇAIS, ÇA, L'HAŸ" },
			Spanish = { "Estadísticas del señor", "ESTADÍSTICAS DEL SEÑOR" },
			Czech = { "Příliš žluťoučký kůň úpěl", "PŘÍLIŠ ŽLUŤOUČKÝ KŮŇ ÚPĚL" },
			Polish = { "Zażółć gęślą jaźń", "ZAŻÓŁĆ GĘŚLĄ JAŹŃ" },
			Turkish = { "ışık", "IŞIK" },
			Russian = { "Настройки: ещё объём", "НАСТРОЙКИ: ЕЩЁ ОБЪЁМ" },
			Ukrainian = { "їжак, ґанок, єдність", "ЇЖАК, ҐАНОК, ЄДНІСТЬ" },
			Greek = {
				"Ρυθμίσεις ήχου, όπλα, ύψος, ώρα",
				"ΡΥΘΜΊΣΕΙΣ ΉΧΟΥ, ΌΠΛΑ, ΎΨΟΣ, ΏΡΑ",
			},
		}) do
			it("raises " .. language .. " text", function()
				assert.are.equal(sample[2], utf8.upper(sample[1]))
				assert.are.equal(sample[2], utf8.upper(sample[2]))
			end)
		end

		it("raises the first and last letter of every range", function()
			local lower = "àöøþāįĳķĺňŋŷźžάέίαρσϋόύώаяѐџѡҁҋҿӂӎӏӑӿ"
			local upper = "ÀÖØÞĀĮĲĶĹŇŊŶŹŽΆΈΊΑΡΣΫΌΎΏАЯЀЏѠҀҊҾӁӍӀӐӾ"
			assert.are.equal(upper, utf8.upper(lower))
		end)

		it("leaves characters without a single upper-case letter alone", function()
			for _, text in ipairs({ "", "ß÷×", "ĸŉ", "ΐΰ", "设置", "€→", "😀", "123 !?" }) do
				assert.are.equal(text, utf8.upper(text))
			end
		end)

		it("returns one value", function()
			assert.are.equal(1, select("#", utf8.upper("a")))
			assert.are.equal(1, select("#", utf8.upper("é")))
		end)

		it("keeps the bytes of an inline colour code", function()
			-- "abc", "é" and "xyzxyzab" are colour bytes here
			assert.are.equal("RED \255abcÉA", utf8.upper("red \255abcéa"))
			assert.are.equal("\255\195\169zÉ", utf8.upper("\255\195\169zé"))
			assert.are.equal("\255\255abÉ", utf8.upper("\255\255abé"))
			assert.are.equal("É\254xyzxyzabÉ\255abcZ", utf8.upper("é\254xyzxyzabé\255abcz"))
			assert.are.equal("A\17abcÉ\18xyzxyzabZ", utf8.upper("a\17abcé\18xyzxyzabz"))
		end)

		it("keeps a colour code cut short by the end of the text", function()
			assert.are.equal("É\255ab", utf8.upper("é\255ab"))
			assert.are.equal("É\255", utf8.upper("é\255"))
			assert.are.equal("É\254abcd", utf8.upper("é\254abcd"))
		end)

		it("keeps the bytes of invalid UTF-8", function()
			assert.are.equal("A\195B", utf8.upper("a\195b"))
			assert.are.equal("\169A\245\128", utf8.upper("\169a\245\128"))
			assert.are.equal("A\208", utf8.upper("a\208"))
		end)
	end)
end)
