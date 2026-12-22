export interface Store { id: string; name: string; address?: string; phone?: string }
export interface Business {
  id: string; name: string; taxNumber?: string; address?: string; phone?: string; currency: string; timezone: string
  vatRegistered: boolean; defaultVat: number; receiptFooter: string; expiryAlertDays: number; paidUntil?: string; plan: string
}
export interface Me {
  id: string; name: string; username: string; kind: 'super_admin' | 'owner' | 'staff'; permissions: string[]
  mustChangePassword: boolean; subscriptionExpired: boolean; business?: Business; stores?: Store[]
}
export interface Product {
  id: string; name: string; categoryId?: string; category?: string; unit: string; salePrice: number; costPrice?: number; vatRate: number
  minStock: number; scaleCode?: string; quick: boolean; barcodes: string[]; qty: number
}
export interface Category { id: string; name: string }
export interface RegisterState { id: string; name: string; shiftId?: string | null; openedAt?: string; openedBy?: string }
export interface CreditCustomer { id: string; name: string; phone?: string; creditLimit?: number | null; balance: number }
export interface Catalog { products: Product[]; categories: Category[]; registers: RegisterState[]; customers: CreditCustomer[]; fetchedAt: number }
export type Method = 'cash' | 'card' | 'credit'
export interface SalePayload {
  id: string; registerId: string; shiftId: string; customerId?: string; soldBy: string; soldAt: string; offline: boolean
  items: { productId: string; qty: number; unitPrice: number; discount: number }[]
  payments: { method: Method; amount: number }[]; tendered?: number
}
export const METHODS: Record<string, string> = { cash: 'Cash', card: 'Kartelë', credit: 'Borxh', till: 'Nga arka', bank: 'Bankë' }
