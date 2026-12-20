import 'models.dart';

/// Starter categories created with a new database. Users can add, rename or
/// hide categories later; built-in ones are hidden rather than deleted.
const defaultCategories = <Category>[
  Category(id: 'food', name: 'Food & Dining', kind: TxType.expense, icon: 'restaurant', color: 0xFFE57373, sort: 10, builtin: true),
  Category(id: 'groceries', name: 'Groceries', kind: TxType.expense, icon: 'cart', color: 0xFF81C784, sort: 20, builtin: true),
  Category(id: 'transport', name: 'Transport', kind: TxType.expense, icon: 'bus', color: 0xFF64B5F6, sort: 30, builtin: true),
  Category(id: 'fuel', name: 'Fuel', kind: TxType.expense, icon: 'fuel', color: 0xFFFF8A65, sort: 40, builtin: true),
  Category(id: 'shopping', name: 'Shopping', kind: TxType.expense, icon: 'bag', color: 0xFFBA68C8, sort: 50, builtin: true),
  Category(id: 'bills', name: 'Bills & Utilities', kind: TxType.expense, icon: 'bolt', color: 0xFFFFB74D, sort: 60, builtin: true),
  Category(id: 'rent', name: 'Rent', kind: TxType.expense, icon: 'home', color: 0xFFA1887F, sort: 70, builtin: true),
  Category(id: 'health', name: 'Health', kind: TxType.expense, icon: 'health', color: 0xFF4DB6AC, sort: 80, builtin: true),
  Category(id: 'entertainment', name: 'Entertainment', kind: TxType.expense, icon: 'movie', color: 0xFFF06292, sort: 90, builtin: true),
  Category(id: 'travel', name: 'Travel', kind: TxType.expense, icon: 'flight', color: 0xFF4FC3F7, sort: 100, builtin: true),
  Category(id: 'education', name: 'Education', kind: TxType.expense, icon: 'school', color: 0xFF7986CB, sort: 110, builtin: true),
  Category(id: 'subscriptions', name: 'Subscriptions', kind: TxType.expense, icon: 'subscriptions', color: 0xFF9575CD, sort: 120, builtin: true),
  Category(id: 'personal', name: 'Personal Care', kind: TxType.expense, icon: 'spa', color: 0xFFF48FB1, sort: 130, builtin: true),
  Category(id: 'gifts', name: 'Gifts & Donations', kind: TxType.expense, icon: 'gift', color: 0xFFFFD54F, sort: 140, builtin: true),
  Category(id: 'emi', name: 'EMI & Loans', kind: TxType.expense, icon: 'bank', color: 0xFF90A4AE, sort: 150, builtin: true),
  Category(id: 'insurance', name: 'Insurance', kind: TxType.expense, icon: 'shield', color: 0xFF4DD0E1, sort: 160, builtin: true),
  Category(id: 'investment', name: 'Investments', kind: TxType.expense, icon: 'savings', color: 0xFFAED581, sort: 170, builtin: true),
  Category(id: 'untracked', name: 'Not in messages', kind: TxType.expense, icon: 'untracked', color: 0xFFB0BEC5, sort: 990, builtin: true),
  Category(id: 'other_expense', name: 'Other', kind: TxType.expense, icon: 'other', color: 0xFFB0BEC5, sort: 999, builtin: true),
  Category(id: 'salary', name: 'Salary', kind: TxType.income, icon: 'work', color: 0xFF66BB6A, sort: 10, builtin: true),
  Category(id: 'interest', name: 'Interest', kind: TxType.income, icon: 'percent', color: 0xFF26A69A, sort: 20, builtin: true),
  Category(id: 'refund', name: 'Refund', kind: TxType.income, icon: 'undo', color: 0xFF42A5F5, sort: 30, builtin: true),
  Category(id: 'cashback', name: 'Cashback & Rewards', kind: TxType.income, icon: 'star', color: 0xFFFFCA28, sort: 40, builtin: true),
  Category(id: 'gift_in', name: 'Gift received', kind: TxType.income, icon: 'gift', color: 0xFFEC407A, sort: 50, builtin: true),
  Category(id: 'from_people', name: 'Money from people', kind: TxType.income, icon: 'people', color: 0xFF90CAF9, sort: 60, builtin: true),
  Category(id: 'untracked_in', name: 'Untracked money in', kind: TxType.income, icon: 'untracked', color: 0xFFB0BEC5, sort: 990, builtin: true),
  Category(id: 'other_income', name: 'Other income', kind: TxType.income, icon: 'other', color: 0xFFB0BEC5, sort: 999, builtin: true),
];
