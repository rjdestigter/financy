// Financy's guide: an Astro Starlight site, published at https://rjdestigter.github.io/financy/ by the Pages
// workflow. The pages are Markdown in src/content/docs; the screens are in src/assets/screens.
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

const repo = 'https://github.com/rjdestigter/financy';

export default defineConfig({
	site: 'https://rjdestigter.github.io',
	base: '/financy',
	integrations: [
		starlight({
			title: 'Financy',
			description:
				'An app for households in Canada that turns bank statements into a day-by-day forecast of every account.',
			logo: { src: './src/assets/logo.svg' },
			favicon: '/favicon.svg',
			social: [{ icon: 'github', label: 'Financy on GitHub', href: repo }],
			editLink: { baseUrl: `${repo}/edit/main/site/` },
			customCss: ['./src/styles/financy.css'],
			lastUpdated: true,
			sidebar: [
				{ label: 'Start here', items: ['getting-started', 'where-it-works', 'web-and-desktop'] },
				{
					label: 'Using Financy',
					items: [
						{
							label: 'Day to day',
							items: [
								{ label: 'All screens', slug: 'day-to-day' },
								'overview',
								'cash-flow',
								'where-it-went',
								'calendar',
								'scheduled',
								'budget',
								'sidebar',
							],
						},
						'bills-and-pay',
						'mortgage-and-retirement',
						'ai-assistants',
						'activity',
						'your-data',
					],
				},
				{
					label: 'For developers',
					items: [
						{ label: 'Contributing', link: `${repo}/blob/main/CONTRIBUTING.md` },
						{ label: 'How the code works', link: `${repo}/blob/main/web/README.md` },
						{ label: 'The assistant connector', link: `${repo}/blob/main/docs/mcp.md` },
						{ label: 'Bill files', link: `${repo}/blob/main/docs/bill-format.md` },
						{ label: 'Receipt files', link: `${repo}/blob/main/docs/receipt-format.md` },
					],
				},
			],
		}),
	],
});
